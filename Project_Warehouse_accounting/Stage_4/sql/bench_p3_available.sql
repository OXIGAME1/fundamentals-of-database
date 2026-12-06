\set p random(1, 20000)
\set wh random(1, 8)
SELECT warehouse.available_qty(:p, :wh);
