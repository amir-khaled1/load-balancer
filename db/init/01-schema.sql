-- =============================================================
-- Projet N°9 – Load Balancer : schéma de l'application social media
-- =============================================================

CREATE TABLE IF NOT EXISTS users (
    id          BIGSERIAL    PRIMARY KEY,
    username    VARCHAR(50)  NOT NULL UNIQUE,
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS posts (
    id               BIGSERIAL    PRIMARY KEY,
    author_id        BIGINT       NOT NULL REFERENCES users(id),
    content          VARCHAR(280) NOT NULL,
    reactions_count  INT          NOT NULL DEFAULT 0,   -- compteur dénormalisé (évite COUNT(*))
    created_at       TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS reactions (
    id          BIGSERIAL    PRIMARY KEY,
    post_id     BIGINT       NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
    user_id     BIGINT       NOT NULL REFERENCES users(id),
    type        VARCHAR(10)  NOT NULL
                CHECK (type IN ('like', 'love', 'haha', 'wow', 'sad', 'angry')),
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CONSTRAINT reactions_post_user_unique UNIQUE (post_id, user_id)  -- une réaction par utilisateur et par post
);

-- Index recommandés par le cahier des charges
CREATE INDEX IF NOT EXISTS idx_posts_id_desc      ON posts (id DESC);
CREATE INDEX IF NOT EXISTS idx_reactions_post_id  ON reactions (post_id);
CREATE INDEX IF NOT EXISTS idx_posts_author_id    ON posts (author_id);
