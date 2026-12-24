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
    created_at          TIMESTAMP NOT NULL DEFAULT NOW()
);

-- ============================================
-- Stored Procedures
-- ============================================

-- REVIEWS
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

DROP FUNCTION IF EXISTS get_reviews(INTEGER, INTEGER);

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