\set cat random(1, 80)
\set wh random(1, 8)
SELECT * FROM warehouse.find_available(:cat, :wh);
