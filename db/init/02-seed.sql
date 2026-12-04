-- =============================================================
-- Jeu de données initial pour les tests de charge
--   10 000 utilisateurs (id 1..10000)
--  100 000 posts
--  ~200 000 réactions (compteurs recalculés ensuite)
-- =============================================================

INSERT INTO users (username)
SELECT 'user_' || g
FROM generate_series(1, 10000) AS g
ON CONFLICT (username) DO NOTHING;

INSERT INTO posts (author_id, content, created_at)
SELECT
    1 + floor(random() * 10000)::bigint,
    'Post de test n°' || g || ' – ' || md5(g::text),
    now() - (100000 - g) * interval '30 seconds'
FROM generate_series(1, 100000) AS g;

INSERT INTO reactions (post_id, user_id, type)
SELECT
    1 + floor(random() * 100000)::bigint,
    1 + floor(random() * 10000)::bigint,
    (ARRAY['like','love','haha','wow','sad','angry'])[1 + floor(random() * 6)::int]
FROM generate_series(1, 200000)
ON CONFLICT (post_id, user_id) DO NOTHING;

UPDATE posts p
SET reactions_count = r.cnt
FROM (SELECT post_id, count(*) AS cnt FROM reactions GROUP BY post_id) r
WHERE r.post_id = p.id;

ANALYZE users;
ANALYZE posts;
ANALYZE reactions;
