'use strict';

const config = require('./config');
const { HttpError } = require('./http');

const REACTION_TYPES = new Set(['like', 'love', 'haha', 'wow', 'sad', 'angry']);
const MAX_CONTENT = 280;

// Les BIGINT/BIGSERIAL reviennent en string depuis pg : on les convertit
// (les id restent bien en dessous de Number.MAX_SAFE_INTEGER).
function toPost(row) {
  return {
    id: Number(row.id),
    author_id: Number(row.author_id),
    author: row.username ?? undefined,
    content: row.content,
    reactions_count: row.reactions_count,
    created_at: row.created_at,
  };
}

function parseId(raw, what = 'id') {
  if (typeof raw !== 'string' || !/^[1-9]\d{0,17}$/.test(raw)) {
    throw new HttpError(what === 'post' ? 404 : 400, `${what} invalide`);
  }
  return raw; // passé en paramètre texte, casté côté SQL en bigint
}

function requireUserId(req) {
  const raw = req.headers['x-user-id'];
  if (typeof raw !== 'string' || !/^[1-9]\d{0,17}$/.test(raw.trim())) {
    throw new HttpError(400, 'En-tête X-User-Id manquant ou invalide');
  }
  return raw.trim();
}

// ---------------------------------------------------------------
// POST /posts  — Écriture : INSERT dans posts
// ---------------------------------------------------------------
async function createPost(pool, req, body) {
  const userId = requireUserId(req);
  const content = body && typeof body.content === 'string' ? body.content.trim() : null;

  if (!content) throw new HttpError(400, 'Le champ "content" est obligatoire');
  if ([...content].length > MAX_CONTENT) {
    throw new HttpError(400, `Le contenu dépasse ${MAX_CONTENT} caractères`);
  }

  try {
    const { rows } = await pool.query(
      `INSERT INTO posts (author_id, content)
       VALUES ($1::bigint, $2)
       RETURNING id, author_id, content, reactions_count, created_at`,
      [userId, content],
    );
    return { status: 201, body: toPost(rows[0]) };
  } catch (err) {
    if (err.code === '23503') throw new HttpError(400, 'Utilisateur inconnu');
    throw err;
  }
}

// ---------------------------------------------------------------
// GET /feed?limit=20&cursor=<id> — Lecture lourde, pagination keyset
// ---------------------------------------------------------------
async function getFeed(pool, query) {
  let limit = config.feed.defaultLimit;
  if (query.has('limit')) {
    limit = Number(query.get('limit'));
    if (!Number.isInteger(limit) || limit < 1 || limit > config.feed.maxLimit) {
      throw new HttpError(400, `limit doit être un entier entre 1 et ${config.feed.maxLimit}`);
    }
  }

  let cursor = null;
  if (query.has('cursor') && query.get('cursor') !== '') {
    cursor = parseId(query.get('cursor'), 'cursor');
  }

  // On lit limit+1 lignes pour savoir s'il existe une page suivante.
  // Deux requêtes distinctes : le planner utilise l'index posts(id DESC)
  // de façon optimale dans les deux cas (pas de "$1 IS NULL OR ...").
  const sql = cursor
    ? `SELECT p.id, p.author_id, u.username, p.content, p.reactions_count, p.created_at
         FROM posts p JOIN users u ON u.id = p.author_id
        WHERE p.id < $1::bigint
        ORDER BY p.id DESC
        LIMIT $2`
    : `SELECT p.id, p.author_id, u.username, p.content, p.reactions_count, p.created_at
         FROM posts p JOIN users u ON u.id = p.author_id
        ORDER BY p.id DESC
        LIMIT $1`;
  const params = cursor ? [cursor, limit + 1] : [limit + 1];

  const { rows } = await pool.query({ name: cursor ? 'feed_cursor' : 'feed_first', text: sql, values: params });

  const hasMore = rows.length > limit;
  const items = (hasMore ? rows.slice(0, limit) : rows).map(toPost);
  const next_cursor = hasMore ? items[items.length - 1].id : null;

  return { status: 200, body: { items, next_cursor } };
}

// ---------------------------------------------------------------
// GET /posts/:id — Lecture légère par clé primaire
// ---------------------------------------------------------------
async function getPost(pool, rawId) {
  const id = parseId(rawId, 'post');
  const { rows } = await pool.query({
    name: 'post_get',
    text: `SELECT p.id, p.author_id, u.username, p.content, p.reactions_count, p.created_at
             FROM posts p JOIN users u ON u.id = p.author_id
            WHERE p.id = $1::bigint`,
    values: [id],
  });
  if (rows.length === 0) throw new HttpError(404, 'Post introuvable');
  return { status: 200, body: toPost(rows[0]) };
}

// ---------------------------------------------------------------
// POST /posts/:id — Réagir : transaction
//   BEGIN ; INSERT reaction ON CONFLICT ; UPDATE compteur ; COMMIT
// ---------------------------------------------------------------
async function reactToPost(pool, req, rawId, body) {
  const postId = parseId(rawId, 'post');
  const userId = requireUserId(req);
  const type = body && typeof body.type === 'string' ? body.type.trim().toLowerCase() : null;
  if (!type || !REACTION_TYPES.has(type)) {
    throw new HttpError(400, `Le champ "type" doit valoir : ${[...REACTION_TYPES].join(', ')}`);
  }

  const client = await pool.connect();
  try {
    await client.query('BEGIN');

    // Si l'utilisateur a déjà réagi, on met seulement à jour le type :
    // le compteur n'est incrémenté que pour une nouvelle réaction.
    // (xmax = 0) est vrai pour une ligne fraîchement insérée.
    const ins = await client.query({
      name: 'react_insert',
      text: `INSERT INTO reactions (post_id, user_id, type)
             VALUES ($1::bigint, $2::bigint, $3)
             ON CONFLICT (post_id, user_id) DO UPDATE SET type = EXCLUDED.type
             RETURNING (xmax = 0) AS inserted`,
      values: [postId, userId, type],
    });
    const inserted = ins.rows[0].inserted;

    // UPDATE (ligne verrouillée jusqu'au COMMIT) ou simple lecture si rien n'a changé.
    const upd = inserted
      ? await client.query({
          name: 'react_update',
          text: `UPDATE posts SET reactions_count = reactions_count + 1
                  WHERE id = $1::bigint RETURNING reactions_count`,
          values: [postId],
        })
      : await client.query({
          name: 'react_read',
          text: 'SELECT reactions_count FROM posts WHERE id = $1::bigint',
          values: [postId],
        });

    await client.query('COMMIT');
    return { status: 200, body: { reactions_count: upd.rows[0].reactions_count } };
  } catch (err) {
    await client.query('ROLLBACK').catch(() => {});
    if (err.code === '23503') {
      // Violation de clé étrangère : post ou utilisateur inexistant
      if (err.constraint && err.constraint.includes('post')) throw new HttpError(404, 'Post introuvable');
      throw new HttpError(400, 'Utilisateur inconnu');
    }
    throw err;
  } finally {
    client.release();
  }
}

module.exports = { createPost, getFeed, getPost, reactToPost, REACTION_TYPES };
