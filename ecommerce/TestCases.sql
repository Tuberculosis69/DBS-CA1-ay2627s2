-- Test cases go here

-- CA1 stored procedure tests
-- Run your schema + functions first, then highlight and run this whole file.
-- The last SELECT shows the results. Afterwards run:  ROLLBACK;
-- Uses its own rows with negative IDs, so your seed data is not touched.
ROLLBACK;
BEGIN;

INSERT INTO member_role (id, name) VALUES (-1, 'test');
INSERT INTO member (id, username, email, dob, password, role, gender) VALUES
 (-1, 'test_author', 'author@test.local', '2000-01-01', 'x', -1, 'M'),
 (-2, 'test_other',  'other@test.local',  '2000-01-01', 'x', -1, 'F');
INSERT INTO product (id, name, unit_price) VALUES
 (-1, 'Test A', 10), (-2, 'Test B', 10), (-3, 'Test C', 10);
INSERT INTO sale_order (id, member_id, order_datetime, status) VALUES
 (-1, -1, NOW(), 'COMPLETED'), (-2, -1, NOW(), 'PACKING');
INSERT INTO sale_order_item (id, sale_order_id, product_id, quantity) VALUES
 (-1, -1, -1, 1), (-2, -2, -2, 1), (-3, -1, -3, 1);

CREATE TEMP TABLE results (
    seq SERIAL, test_id TEXT, description TEXT,
    expected TEXT, actual TEXT, pass BOOLEAN
) ON COMMIT DROP;

-- Runs one query; "actual" is its value, or the error message it raised
CREATE FUNCTION pg_temp.t(p_id TEXT, p_desc TEXT, p_sql TEXT, p_expected TEXT)
RETURNS VOID LANGUAGE plpgsql AS $f$
DECLARE v_actual TEXT;
BEGIN
    BEGIN
        EXECUTE p_sql INTO v_actual;
    EXCEPTION WHEN OTHERS THEN
        v_actual := SQLERRM;
    END;
    INSERT INTO results (test_id, description, expected, actual, pass)
    VALUES (p_id, p_desc, p_expected, v_actual, v_actual IS NOT DISTINCT FROM p_expected);
END;
$f$;

-- Test author's review of product A (rid) and product C (rid2); comment id by text
CREATE FUNCTION pg_temp.rid() RETURNS INTEGER LANGUAGE sql AS
$f$ SELECT id FROM review WHERE member_id = -1 AND product_id = -1 $f$;
CREATE FUNCTION pg_temp.rid2() RETURNS INTEGER LANGUAGE sql AS
$f$ SELECT id FROM review WHERE member_id = -1 AND product_id = -3 $f$;
CREATE FUNCTION pg_temp.cid(p_text TEXT) RETURNS INTEGER LANGUAGE sql AS
$f$ SELECT id FROM comment WHERE member_id IN (-1, -2) AND comment_text = p_text $f$;

-- ============ create_review ============
SELECT pg_temp.t('R01','Member missing', $q$SELECT create_review(-99,-1,5,'x')$q$, 'Member does not exist.');
SELECT pg_temp.t('R02','Product missing', $q$SELECT create_review(-1,-99,5,'x')$q$, 'Product does not exist.');
SELECT pg_temp.t('R03','Rating NULL', $q$SELECT create_review(-1,-1,NULL,'x')$q$, 'Rating is NULL or is not between 1-5.');
SELECT pg_temp.t('R04','Rating 0', $q$SELECT create_review(-1,-1,0,'x')$q$, 'Rating is NULL or is not between 1-5.');
SELECT pg_temp.t('R05','Rating 6', $q$SELECT create_review(-1,-1,6,'x')$q$, 'Rating is NULL or is not between 1-5.');
SELECT pg_temp.t('R06','Text 2001 chars', $q$SELECT create_review(-1,-1,5,repeat('a',2001))$q$, 'Review length is too long (Up to 2000 characters).');
SELECT pg_temp.t('R07','Order not completed', $q$SELECT create_review(-1,-2,5,'x')$q$, 'Sale order is not completed.');
SELECT pg_temp.t('R08','Valid: rating 5, 2000 chars', $q$SELECT 'OK' FROM create_review(-1,-1,5,repeat('a',2000))$q$, 'OK');
SELECT pg_temp.t('R09','Duplicate review', $q$SELECT create_review(-1,-1,5,'x')$q$, 'Member has an existing review for the product.');
SELECT pg_temp.t('R10','Valid: rating 1', $q$SELECT 'OK' FROM create_review(-1,-3,1,'x')$q$, 'OK');
SELECT pg_temp.t('R11','Only 2 rows inserted', $q$SELECT count(*) FROM review WHERE member_id = -1$q$, '2');

-- ============ update_review ============
UPDATE review SET last_updated = '2020-01-01' WHERE member_id = -1;
SELECT pg_temp.t('U01','Review missing', $q$SELECT update_review(-99,-1,3,'x')$q$, 'Review does not exist.');
SELECT pg_temp.t('U02','Not the owner', $q$SELECT update_review(pg_temp.rid(),-2,3,'x')$q$, 'Review does not belong to the member.');
SELECT pg_temp.t('U03','Rating 6', $q$SELECT update_review(pg_temp.rid(),-1,6,'x')$q$, 'Rating is NULL or is not between 1-5.');
SELECT pg_temp.t('U04','Text 2001 chars', $q$SELECT update_review(pg_temp.rid(),-1,3,repeat('a',2001))$q$, 'Review length is too long (Up to 2000 characters).');
SELECT pg_temp.t('U05','Valid update', $q$SELECT 'OK' FROM update_review(pg_temp.rid(),-1,3,'edited')$q$, 'OK');
SELECT pg_temp.t('U06','Row and last_updated changed', $q$SELECT rating || ' ' || review_text || ' ' || (last_updated = NOW())::text FROM review WHERE id = pg_temp.rid()$q$, '3 edited true');

-- ============ get_reviews ============
SELECT pg_temp.t('G01','Member missing', $q$SELECT count(*) FROM get_reviews(-99)$q$, 'Member does not exist.');
SELECT pg_temp.t('G02','All own reviews', $q$SELECT count(*) FROM get_reviews(-1)$q$, '2');
SELECT pg_temp.t('G03','Single review filter', $q$SELECT count(*) FROM get_reviews(-1, pg_temp.rid())$q$, '1');
SELECT pg_temp.t('G04','Member with no reviews', $q$SELECT count(*) FROM get_reviews(-2)$q$, '0');
SELECT pg_temp.t('G05','Newest first', $q$SELECT product_name FROM get_reviews(-1) LIMIT 1$q$, 'Test A');

-- ============ create_comment ============
SELECT pg_temp.t('C01','Member missing', $q$SELECT create_comment(pg_temp.rid(),-99,NULL,'x')$q$, 'Member does not exist.');
SELECT pg_temp.t('C02','Review missing', $q$SELECT create_comment(-99,-2,NULL,'x')$q$, 'Review does not exist.');
SELECT pg_temp.t('C03','Text NULL', $q$SELECT create_comment(pg_temp.rid(),-2,NULL,NULL)$q$, 'Comment cannot be NULL.');
SELECT pg_temp.t('C04','Spaces only', $q$SELECT create_comment(pg_temp.rid(),-2,NULL,'   ')$q$, 'Comment cannot be blank.');
SELECT pg_temp.t('C05','Text 1001 chars', $q$SELECT create_comment(pg_temp.rid(),-2,NULL,repeat('a',1001))$q$, 'Comment length is too long (Up to 1000 characters).');
SELECT pg_temp.t('C06','Author starts a thread', $q$SELECT create_comment(pg_temp.rid(),-1,NULL,'x')$q$, 'You cannot start a comment on your own review.');
SELECT pg_temp.t('C07','Valid top-level', $q$SELECT 'OK' FROM create_comment(pg_temp.rid(),-2,NULL,'top')$q$, 'OK');
SELECT pg_temp.t('C08','Author may reply', $q$SELECT 'OK' FROM create_comment(pg_temp.rid(),-1,pg_temp.cid('top'),'reply')$q$, 'OK');
SELECT pg_temp.t('C09','Reply to a reply', $q$SELECT 'OK' FROM create_comment(pg_temp.rid(),-2,pg_temp.cid('reply'),'reply2')$q$, 'OK');
SELECT pg_temp.t('C10','Parent missing', $q$SELECT create_comment(pg_temp.rid(),-2,-99,'x')$q$, 'Parent comment does not exist in this review.');
SELECT pg_temp.t('C11','Parent in another review', $q$SELECT create_comment(pg_temp.rid2(),-2,pg_temp.cid('top'),'x')$q$, 'Parent comment does not exist in this review.');
SELECT pg_temp.t('C12','Valid: 1000 chars', $q$SELECT 'OK' FROM create_comment(pg_temp.rid(),-2,NULL,repeat('a',1000))$q$, 'OK');

-- ============ get_comments ============
SELECT pg_temp.t('L01','Review missing', $q$SELECT count(*) FROM get_comments(-99)$q$, 'Review does not exist.');
SELECT pg_temp.t('L02','Review with no comments', $q$SELECT count(*) FROM get_comments(pg_temp.rid2())$q$, '0');
SELECT pg_temp.t('L03','All comments returned', $q$SELECT count(*) FROM get_comments(pg_temp.rid())$q$, '4');
SELECT pg_temp.t('L04','Depth and thread order', $q$SELECT string_agg(depth_val::text, ',') FROM get_comments(pg_temp.rid())$q$, '1,2,3,1');

-- ============ delete_comment ============
SELECT pg_temp.t('D01','Comment missing', $q$SELECT delete_comment(-99,-2)$q$, 'Comment does not exist.');
SELECT pg_temp.t('D02','Not the owner', $q$SELECT delete_comment(pg_temp.cid('top'),-1)$q$, 'This comment does not belong to you.');
SELECT pg_temp.t('D03','Valid delete', $q$SELECT 'OK' FROM delete_comment(pg_temp.cid('top'),-2)$q$, 'OK');
SELECT pg_temp.t('D04','Delete twice', $q$SELECT delete_comment((SELECT id FROM comment WHERE review_id = pg_temp.rid() AND is_deleted),-2)$q$, 'Comment has already been deleted.');
SELECT pg_temp.t('D05','Row kept and marked', $q$SELECT comment_text FROM comment WHERE review_id = pg_temp.rid() AND is_deleted$q$, 'comment deleted by user');
SELECT pg_temp.t('D06','Replies kept', $q$SELECT count(*) FROM get_comments(pg_temp.rid())$q$, '4');
-- Newline-only text (last, so it cannot affect the counts above)
SELECT pg_temp.t('C13','Newlines only', $q$SELECT create_comment(pg_temp.rid(),-2,NULL,E'\n\n')$q$, 'Comment cannot be blank.');

-- ============ delete_review ============
SELECT pg_temp.t('X01','Review missing', $q$SELECT delete_review(-99,-1)$q$, 'Review does not exist.');
SELECT pg_temp.t('X02','Not the owner', $q$SELECT delete_review(pg_temp.rid(),-2)$q$, 'Review does not belong to the member.');
SELECT pg_temp.t('X03','Valid delete', $q$SELECT 'OK' FROM delete_review(pg_temp.rid(),-1)$q$, 'OK');
SELECT pg_temp.t('X04','Comments and replies cascaded', $q$SELECT count(*) FROM comment WHERE member_id IN (-1,-2)$q$, '0');

SELECT test_id, description, expected, actual, pass FROM results ORDER BY seq;