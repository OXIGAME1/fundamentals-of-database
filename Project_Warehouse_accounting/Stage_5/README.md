## Этап 5 - Реализация
Этап посвящён превращению проекта в работающую базу данных PostgreSQL: созданы все объекты, загружены начальные данные, составлен каталог запросов к задачам из ТЗ, проверены все ограничения и бизнес-правила, показаны изменение данных в транзакциях и выгрузка отчёта в Excel.

### Папка sql
| Файл | Содержимое |
|---|---|
| `video_3_zaprosa.sql` | Три запроса для видео-демонстрации (поиск товара, FIFO, проверка ограничения) |
| `00_install_all.sql` | Всё для создания базы одним файлом (01–04) — удобно для pgAdmin |
| `01_schema.sql` | DDL: 19 таблиц, 79 именованных ограничений (PK, FK, UNIQUE, CHECK), индексы |
| `02_logic.sql` | Триггеры бизнес-правил Б1–Б17 и функции операций склада (приёмка, отгрузка по FIFO, перемещение, поиск) |
| `03_views_roles.sql` | Представления (VIEW) для отчётов, роли и права (GRANT/REVOKE) |
| `04_seed.sql` | Начальные данные: все значения справочников, NULL и граничные случаи |
| `05_queries.sql` | Каталог из 15 запросов к задачам ТЗ |
| `06_constraint_checks.sql` | 45 проверок: нарушение каждого ограничения и правила (ожидаемые ошибки) |
| `07_dml_export.sql` | UPDATE/DELETE в транзакциях с контрольным SELECT, выгрузка CSV |
| `stock_report.csv` | Пример выгрузки отчёта по остаткам для Excel |
| `08_load_test.sql`, `bench_*.sql` | К этапу 4: данные в объёме «5 лет» и замеры требований П1–П5 |
| `run_all.sh` | Создание БД и прогон скриптов 01–07 одной командой |

### Запуск
В pgAdmin: создать базу `warehouse`, открыть Query Tool, загрузить `00_install_all.sql` и нажать Execute (F5). Затем открыть `05_queries.sql` и выполнять запросы по одному (выделить запрос → F5).

В psql:
```
createdb warehouse
psql -d warehouse -f 01_schema.sql -f 02_logic.sql -f 03_views_roles.sql -f 04_seed.sql
psql -d warehouse -f 05_queries.sql
psql -d warehouse -f 06_constraint_checks.sql
psql -d warehouse -f 07_dml_export.sql
```

### Скриншоты выполнения (pgAdmin 4, PostgreSQL 17)
| | |
|---|---|
| Установка базы и структура (19 таблиц) | ![](screenshots/01_install.jpg) |
| Таблица-связка M:N supply_item | ![](screenshots/02_supply_item.jpg) |
| Q1. Поиск доступных товаров (П1) | ![](screenshots/03_q1_search.jpg) |
| Q4. Низкие остатки (П5) | ![](screenshots/04_q4_low_stock.jpg) |
| Q6. История поступления, FIFO (Б5) | ![](screenshots/05_q6_fifo.jpg) |
| Q13. NOT EXISTS по связи M:N | ![](screenshots/06_q13_not_exists.jpg) |
| C2. Составной PK pk_order_item | ![](screenshots/07_c2_pk.jpg) |
| C6. Составной FK fk_movement_supply_item | ![](screenshots/08_c6_fk.jpg) |
| C24. Нарушение CHECK | ![](screenshots/09_c24_check.jpg) |
| C33. Триггер бизнес-правила Б1 | ![](screenshots/10_c33_trigger_b1.jpg) |
