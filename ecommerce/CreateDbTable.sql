-- ============================================
-- CREATE DATABASE (run separately in psql)
-- ============================================
-- CREATE DATABASE ecommerce;

-- ============================================
-- DROP EXISTING TABLES (for clean setup)
-- ============================================

DROP TABLE IF EXISTS public.sale_order_item CASCADE;
DROP TABLE IF EXISTS public.sale_order CASCADE;
DROP TABLE IF EXISTS public.member CASCADE;
DROP TABLE IF EXISTS public.member_role CASCADE;
DROP TABLE IF EXISTS public.product CASCADE;
DROP TABLE IF EXISTS public.comment CASCADE;
DROP TABLE IF EXISTS public.review CASCADE;

-- ============================================
-- DROP EXISTING FUNCTIONS
-- ============================================

-- Reviews
DROP FUNCTION IF EXISTS create_review(INTEGER, INTEGER, INTEGER, VARCHAR);
DROP FUNCTION IF EXISTS update_review(INTEGER, INTEGER, INTEGER, VARCHAR);
DROP FUNCTION IF EXISTS delete_review(INTEGER, INTEGER);
DROP FUNCTION IF EXISTS get_reviews(INTEGER);
DROP FUNCTION IF EXISTS get_reviews(INTEGER, INTEGER);

-- Comments
DROP FUNCTION IF EXISTS create_comment(INTEGER, INTEGER, INTEGER, VARCHAR);
DROP FUNCTION IF EXISTS delete_comment(INTEGER, INTEGER);
DROP FUNCTION IF EXISTS delete_comment(INTEGER, INTEGER, INTEGER);
DROP FUNCTION IF EXISTS get_comments(INTEGER);
DROP FUNCTION IF EXISTS get_comments(INTEGER, INTEGER);

-- ============================================
-- CREATE TABLES (Pre-existing schema)
-- ============================================

CREATE TABLE public.member_role (
    id SERIAL PRIMARY KEY,
    name CHARACTER VARYING(25)
);

CREATE TABLE public.member (
    id SERIAL PRIMARY KEY,
    username CHARACTER VARYING(50) NOT NULL UNIQUE,
    email CHARACTER VARYING(50) NOT NULL UNIQUE,
    dob DATE NOT NULL,
    password CHARACTER VARYING(255) NOT NULL,
    role INTEGER NOT NULL,
    gender CHARACTER(1) NOT NULL,
    CONSTRAINT fk_member_role_id FOREIGN KEY (role) REFERENCES public.member_role(id)
);

CREATE TABLE public.product (
    id SERIAL PRIMARY KEY,
    name CHARACTER VARYING(255),
    description TEXT,
    unit_price NUMERIC NOT NULL,
    stock_quantity NUMERIC DEFAULT 0 NOT NULL,
    country CHARACTER VARYING(100),
    product_type CHARACTER VARYING(50),
    image_url CHARACTER VARYING(255) DEFAULT '/images/product.png',
    manufactured_on TIMESTAMP WITHOUT TIME ZONE
);

CREATE TABLE public.sale_order (
    id SERIAL PRIMARY KEY,
    member_id INTEGER,
    order_datetime TIMESTAMP WITHOUT TIME ZONE NOT NULL,
    status CHARACTER VARYING(10),
    CONSTRAINT fk_sale_order_member FOREIGN KEY (member_id) REFERENCES public.member(id)
);

CREATE TABLE public.sale_order_item (
    id SERIAL PRIMARY KEY,
    sale_order_id INTEGER NOT NULL,
    product_id INTEGER NOT NULL,
    quantity NUMERIC NOT NULL,
    CONSTRAINT fk_sale_order_item_sale_order FOREIGN KEY (sale_order_id) REFERENCES public.sale_order(id),
    CONSTRAINT fk_sale_order_item_product FOREIGN KEY (product_id) REFERENCES public.product(id)
);

-- ============================================
-- CREATE TABLES (Additional review schema)
-- ============================================

CREATE TABLE review (
    id              SERIAL PRIMARY KEY,
    member_id       INTEGER NOT NULL REFERENCES member(id),
    product_id      INTEGER NOT NULL REFERENCES product(id),
    rating          INTEGER NOT NULL CHECK (rating BETWEEN 1 AND 5),
    review_text     VARCHAR(2000),
    last_updated    TIMESTAMP NOT NULL DEFAULT NOW()
);  
-- One review per product: two simultaneous requests could both pass check 6 in create_review.
ALTER TABLE review ADD CONSTRAINT uq_review_member_product UNIQUE (member_id, product_id);

CREATE TABLE comment (
    id                  SERIAL PRIMARY KEY,
    review_id           INTEGER NOT NULL REFERENCES review(id) ON DELETE CASCADE,
    member_id           INTEGER NOT NULL REFERENCES member(id),
    parent_comment_id   INTEGER REFERENCES comment(id) ON DELETE CASCADE,
    comment_text        VARCHAR(1000) NOT NULL,
    is_deleted          BOOLEAN NOT NULL DEFAULT FALSE, -- soft delete param
    created_at          TIMESTAMP NOT NULL DEFAULT NOW()
);

-- ========================================================================================
--                                     Stored Procedures
-- ========================================================================================

-- ============================================
-- REVIEWS
-- ============================================
CREATE OR REPLACE FUNCTION create_review(
    p_member_id   INTEGER,
    p_product_id  INTEGER,
    p_rating      INTEGER,
    p_review_text VARCHAR
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_review_id INTEGER;
BEGIN
    -- 1. Member must exist
    IF NOT EXISTS (SELECT 1 FROM member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member does not exist.';
    END IF;

    -- 2. product must exist
    IF NOT EXISTS (SELECT 1 FROM product WHERE id = p_product_id) THEN
        RAISE EXCEPTION 'Product does not exist.';
    END IF;

    -- 3. rating must not be NULL and must be between 1 and 5
    IF p_rating IS NULL OR p_rating < 1 OR p_rating > 5 THEN
        RAISE EXCEPTION 'Rating is NULL or is not between 1-5.';
    END IF;

    -- 4. review text length check
    IF p_review_text IS NOT NULL AND LENGTH(p_review_text) > 2000 THEN
        RAISE EXCEPTION 'Review length is too long (Up to 2000 characters).';
    END IF;
    
    -- 5. member must have a COMPLETED order containing this product
    IF NOT EXISTS (
            SELECT 1 FROM sale_order so
            INNER JOIN sale_order_item soi ON soi.sale_order_id = so.id
            WHERE so.member_id = p_member_id
                AND soi.product_id = p_product_id
                AND so.status = 'COMPLETED'
        ) THEN
        RAISE EXCEPTION 'Sale order is not completed.';
    END IF;

    -- 6. One review per member per product check for an existing review
    IF EXISTS (
            SELECT 1 FROM review 
            WHERE member_id = p_member_id
            AND product_id = p_product_id
        ) THEN 
        RAISE EXCEPTION 'Member has an existing review for the product.';
    END IF;

    INSERT INTO review (member_id, product_id, rating, review_text)
    VALUES (p_member_id, p_product_id, p_rating, p_review_text)
    RETURNING id INTO v_review_id;

    RETURN v_review_id;
END;
$$;

CREATE OR REPLACE FUNCTION update_review(
    p_review_id   INTEGER,
    p_member_id   INTEGER,
    p_rating      INTEGER,
    p_review_text VARCHAR
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_review_id INTEGER;
BEGIN
    -- 1. Review must exist
    IF NOT EXISTS (SELECT 1 FROM review WHERE id = p_review_id) THEN
        RAISE EXCEPTION 'Review does not exist.';
    END IF;

    -- 2. Belongs to member
    IF NOT EXISTS (SELECT 1 FROM review WHERE id = p_review_id AND member_id = p_member_id) THEN
        RAISE EXCEPTION 'Review does not belong to the member.';
    END IF;

    -- 3. rating must not be NULL and must be between 1 and 5
    IF p_rating IS NULL OR p_rating < 1 OR p_rating > 5 THEN
        RAISE EXCEPTION 'Rating is NULL or is not between 1-5.';
    END IF;

    -- 4. review text length check
    IF p_review_text IS NOT NULL AND LENGTH(p_review_text) > 2000 THEN
        RAISE EXCEPTION 'Review length is too long (Up to 2000 characters).';
    END IF;

    UPDATE review
    SET
        rating       = p_rating,
        review_text  = p_review_text,
        last_updated = NOW()
    WHERE id = p_review_id AND member_id = p_member_id
    RETURNING id INTO v_review_id;

    RETURN v_review_id;
END;
$$;

CREATE OR REPLACE FUNCTION delete_review(
    p_review_id   INTEGER,
    p_member_id   INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_review_id INTEGER;
BEGIN
    -- 1. Review must exist
    IF NOT EXISTS (SELECT 1 FROM review WHERE id = p_review_id) THEN
        RAISE EXCEPTION 'Review does not exist.';
    END IF;

    -- 2. Belongs to member
    IF NOT EXISTS (SELECT 1 FROM review WHERE id = p_review_id AND member_id = p_member_id) THEN
        RAISE EXCEPTION 'Review does not belong to the member.';
    END IF;

    DELETE FROM review
    WHERE id = p_review_id AND member_id = p_member_id
    RETURNING id INTO v_review_id;

    RETURN v_review_id;
END;
$$;

CREATE OR REPLACE FUNCTION get_reviews(
    p_member_id   INTEGER,
    p_review_id   INTEGER DEFAULT NULL
)
RETURNS TABLE (
    review_id     INTEGER,
    product_name  VARCHAR,
    rating        INTEGER,
    review_text   VARCHAR,
    last_updated  TIMESTAMP
)
LANGUAGE plpgsql
AS $$
BEGIN

    -- 1. Check if member exists
    IF NOT EXISTS (SELECT 1 FROM member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member does not exist.';
    END IF;

    RETURN QUERY
    SELECT r.id, p.name, r.rating, r.review_text, r.last_updated
    FROM review r
    INNER JOIN product p ON p.id = r.product_id
    WHERE r.member_id = p_member_id
        AND (p_review_id IS NULL OR r.id = p_review_id)
    ORDER BY r.last_updated DESC;
END;
$$;

-- COMMENTS
CREATE OR REPLACE FUNCTION create_comment(
    p_review_id             INTEGER,
    p_member_id             INTEGER,
    p_parent_comment_id     INTEGER,
    p_comment_text          VARCHAR
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_comment_id INTEGER;
BEGIN
    -- 1. Member must exist
    IF NOT EXISTS (SELECT 1 FROM member WHERE id = p_member_id) THEN
        RAISE EXCEPTION 'Member does not exist.';
    END IF;

    -- 2. Review must exist
    IF NOT EXISTS (SELECT 1 FROM review WHERE id = p_review_id) THEN
        RAISE EXCEPTION 'Review does not exist.';
    END IF;

    -- 3. Review text is NOT NULL
    IF p_comment_text IS NULL THEN
        RAISE EXCEPTION 'Comment cannot be NULL.';
    END IF;

    -- 4. Review text length check
    IF p_comment_text IS NOT NULL AND LENGTH(p_comment_text) > 1000 THEN
        RAISE EXCEPTION 'Comment length is too long (Up to 1000 characters).';
    END IF;

    -- 5. Reject blank comments (only spaces and such)
    IF TRIM(p_comment_text) = '' THEN
        RAISE EXCEPTION 'Comment cannot be blank.';
    END IF;
    
    -- 6. Check if commentor is commenting on their own review
    IF p_parent_comment_id IS NULL AND EXISTS (
            SELECT 1 FROM review
            WHERE id = p_review_id AND member_id = p_member_id
        ) THEN
        RAISE EXCEPTION 'You cannot start a comment on your own review.';
    END IF;

    -- 7. Check if the parent comment exists
    IF p_parent_comment_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM comment
            WHERE id = p_parent_comment_id AND review_id = p_review_id
        ) THEN
        RAISE EXCEPTION 'Parent comment does not exist in this review.';
    END IF;

    INSERT INTO comment (review_id, member_id, parent_comment_id, comment_text, created_at)
    VALUES (p_review_id, p_member_id, p_parent_comment_id, p_comment_text, NOW())
    RETURNING id INTO v_comment_id;

    RETURN v_comment_id;
END;
$$;

-- delete_comment
-- TODO DESIGN DECISION:
-- Will set comment to 'comment deleted by user' and keep its children, instead of wiping it from the database
CREATE OR REPLACE FUNCTION delete_comment(
    p_comment_id   INTEGER,
    p_member_id    INTEGER
)
RETURNS INTEGER
LANGUAGE plpgsql
AS $$
BEGIN
    -- 1. Comment must exist
    IF NOT EXISTS (SELECT 1 FROM comment WHERE id = p_comment_id) THEN
        RAISE EXCEPTION 'Comment does not exist.';
    END IF;

    -- 2. Comment must belong to the member
    IF NOT EXISTS (SELECT 1 FROM comment WHERE id = p_comment_id AND member_id = p_member_id) THEN
        RAISE EXCEPTION 'This comment does not belong to you.';
    END IF;

    -- 3. Comment must not already be deleted
    IF EXISTS (SELECT 1 FROM comment WHERE id = p_comment_id AND is_deleted) THEN
        RAISE EXCEPTION 'Comment has already been deleted.';
    END IF;

    -- Soft delete so that replies are kept
    UPDATE comment
    SET comment_text = 'comment deleted by user',
        is_deleted = TRUE
    WHERE id = p_comment_id;

    RETURN p_comment_id;
END;
$$;

-- get_comments
CREATE OR REPLACE FUNCTION get_comments(
    p_review_id   INTEGER
)
RETURNS TABLE (
    comment_id          INTEGER,
    member_id           INTEGER,
    username            VARCHAR,
    comment_text        VARCHAR,
    parent_comment_id   INTEGER,
    depth_val           INTEGER,
    is_deleted          BOOLEAN
)
LANGUAGE plpgsql
AS $$
BEGIN
    -- 1. Review must exist
    IF NOT EXISTS (SELECT 1 FROM review r WHERE r.id = p_review_id) THEN
        RAISE EXCEPTION 'Review does not exist.';
    END IF;

    RETURN QUERY
    WITH RECURSIVE thread AS (
        -- Top-level comments
        SELECT c.id, c.member_id, c.comment_text, c.parent_comment_id,
               1 AS depth_val, c.is_deleted,
               ARRAY[c.id] AS path
        FROM comment c
        WHERE c.review_id = p_review_id
          AND c.parent_comment_id IS NULL

        UNION ALL

        -- Replies, one level deeper each time
        SELECT c.id, c.member_id, c.comment_text, c.parent_comment_id,
               t.depth_val + 1, c.is_deleted,
               t.path || c.id
        FROM comment c
        INNER JOIN thread t ON c.parent_comment_id = t.id
    )
    SELECT t.id, t.member_id, m.username, t.comment_text,
           t.parent_comment_id, t.depth_val, t.is_deleted
    FROM thread t
    INNER JOIN member m ON m.id = t.member_id
    ORDER BY t.path;
END;
$$;

-- ORDER SUMMARY
-- get_sale_order_summary