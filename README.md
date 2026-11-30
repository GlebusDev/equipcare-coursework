# EquipCare

Стартовая PostgreSQL-база для информационной системы управления техническим обслуживанием и ремонтом оборудования. Четыре Python-модуля работают с одними и теми же объектами. Например, планировщик видит цикл ТО насоса, исполнитель регистрирует работы по связанному заданию, а аналитик получает фактический простой и подтверждённые расходы.

## Веб-приложение 3.1

Реестр оборудования и комплектующих работает на FastAPI, SQLAlchemy, PostgreSQL, Redis и React. [Сценарий показа, API и тесты](docs/registry.md) · [Модель данных](docs/model.md) · [Команда и вклад](TEAM.md).

## Первый запуск

Понадобится Docker с командой `docker compose`. В Windows запустите Docker Desktop в режиме Linux-контейнеров. Скопируйте настройки из корня своей копии репозитория в PowerShell.

```powershell
Copy-Item .env.example .env
```

В Linux и macOS первая команда — `cp .env.example .env`. Задайте в `.env` два локальных пароля, `POSTGRES_PASSWORD` для владельца БД и `APP_DB_PASSWORD` для Python. Если порт 5432 занят, измените `DB_PORT` до запуска, например на 55432. Сохраните этот файл для следующих запусков.

```sh
docker compose up -d --build --wait
docker compose exec -T db equipcare-db demo
docker compose exec -T db equipcare-db check
```

Первая команда поднимает PostgreSQL 16 и применяет миграции на новом томе. Вторая загружает учебный цех, третья проверяет данные под ролью приложения. При успешной проверке последняя строка начинается с `OK`. Для чистой БД достаточно первой команды. Повторная загрузка демонабора сохраняет уже введённые данные.

Для входа в веб-приложение задайте в локальном `.env` два разных пароля длиной от 12 символов: `DEMO_EDITOR_PASSWORD` для `demo.assets` и `DEMO_READER_PASSWORD` для `demo.tech`. После загрузки учебного цеха выполните:

```sh
docker compose run --rm --no-deps migrate python -m app.demo_users
```

Откройте http://127.0.0.1:8000 или порт из `WEB_PORT`. Вход специалиста позволяет редактировать реестр, вход исполнителя — просматривать разрешённое оборудование. При существующем томе сначала примените SQL-миграции исходного проекта, затем `docker compose run --rm migrate alembic upgrade head`. Для отдельного запуска приложения с PostgreSQL на Mac см. [инструкцию](docs/registry.md#нативный-запуск-с-существующей-бд).

| Параметр | По умолчанию |
| --- | --- |
| Хост и порт с компьютера разработчика | `127.0.0.1:5432` |
| Хост и порт из другого сервиса в том же Compose | `db:5432` |
| Имя БД | `equipcare` |
| Пользователь приложения | `equipcare_app`, пароль из `APP_DB_PASSWORD` |
| Владелец для миграций | `equipcare_owner`, пароль из `POSTGRES_PASSWORD` |
| Данные | Именованный Docker-том `pgdata` проекта `equipcare` |

## Подключение через pgAdmin

Если у вас уже есть `.env`, добавьте в него три строки `PGADMIN_*` из `.env.example`. Задайте свой пароль в `PGADMIN_PASSWORD`. По умолчанию веб-интерфейс открывается на порту 5051. Если порт занят, измените `PGADMIN_PORT` до запуска.

```sh
docker compose up -d --wait pgadmin
```

1. Откройте [pgAdmin на этом компьютере](http://127.0.0.1:5051). Войдите с адресом из `PGADMIN_EMAIL` и паролем из `PGADMIN_PASSWORD`.
2. В дереве откройте **Servers → EquipCare**. Сервер уже настроен на `db:5432` внутри Docker. В запросе пароля PostgreSQL введите `APP_DB_PASSWORD` для пользователя `equipcare_app`.
3. Откройте **Databases → equipcare → Schemas**, чтобы посмотреть таблицы. Если меняли `POSTGRES_DB`, выберите своё имя базы в списке.

Для отдельного pgAdmin Desktop зарегистрируйте сервер с хостом `127.0.0.1`, портом из `DB_PORT` и базой из `POSTGRES_DB`. Пользователь и пароль те же, `equipcare_app` и `APP_DB_PASSWORD`.

Контейнер сохраняет настройки и учётную запись pgAdmin в томе `pgadmin_data`. Email и пароль из `.env` используются при создании этой учётной записи во время первого запуска. Веб-интерфейс можно остановить командой `docker compose stop pgadmin`. Для остановки всего проекта с pgAdmin используйте `docker compose --profile tools down`.

## Где работает каждый участник

| Подсистема | Схема | С чего начать |
| --- | --- | --- |
| 1. Учёт оборудования и комплектующих | `assets` | `equipment` — карточка по инвентарному номеру, `assignment` — места и ответственные, `installation` — состав на дату, `current_reading` — действующие показания. |
| 2. Планирование ТО и ремонта | `planning` | `service_rule`, `rule_version` и `cycle` задают сроки. `due_status` показывает наступившие ТО, `work_order` и `order_event` содержат задания и историю изменений. |
| 3. Неисправности и выполненные работы | `repairs` | `fault` — сообщение о неисправности, `operation`, `labor`, `material` и `external_service` — факт по заданию, `downtime` — остановка, `acceptance` — техническая приёмка. |
| 4. История и аналитика эксплуатации | `analytics` | `equipment_history` — лента событий, `availability` — простои, `current_cost` — подтверждённые затраты, `asset_value` — стоимость владения и амортизация. |

`core` хранит общие данные сотрудников, ролей, областей доступа, аудита и вложений. Связи, правила записи и точки расширения описаны в [модели БД](docs/model.md).

## Что посмотреть на демоданных

Набор содержит три типа оборудования, два места эксплуатации и пять сотрудников. Эти запросы можно выполнить в консоли, открытой командой `docker compose exec db equipcare-db sql`.

```sql
-- У компрессора К-1 порог 1250 ч и последнее показание 1260 ч.
SELECT e.inventory_no, d.title, d.due_on, d.due_hours, d.latest_hours, d.excess_hours, d.due_status
FROM planning.due_status d
JOIN assets.equipment e ON e.id = d.equipment_id
ORDER BY e.inventory_no;

-- У насоса за смену 1 час планового и 3 часа внепланового простоя.
SELECT a.* FROM assets.equipment e
CROSS JOIN LATERAL analytics.availability(
    e.id, '2025-02-20 08:00+03', '2025-02-20 16:00+03', '2025-02-20 16:00+03'
) a WHERE e.inventory_no = 'DEMO-P-001';

-- На 28 февраля расходы составляют 6400 ₽, стоимость владения 126400 ₽, амортизация 3000 ₽.
SELECT v.* FROM assets.equipment e
CROSS JOIN LATERAL analytics.asset_value(e.id, DATE '2025-02-28') v
WHERE e.inventory_no = 'DEMO-P-001';
```

Календарное ТО насоса технически принято и ожидает проверки затрат. Ремонт уплотнения прошёл обе стадии. Сумму ремонта составляют 2 часа по 1 200 ₽, деталь за 3 000 ₽ и испытание за 1 000 ₽. Исходные строки и действующая редакция доступны в `analytics.work_cost_line` и `analytics.current_cost`. Для выхода из консоли введите `\q`.

## Подключение из Python

Рабочий пример читает `.env` из корня репозитория и выводит инвентарные номера. В Windows его можно запустить в отдельном виртуальном окружении.

```powershell
py -3 -m venv .venv
.\.venv\Scripts\python -m pip install -r requirements.txt
.\.venv\Scripts\python examples/connect.py
```

В Linux и macOS используйте `python3 -m venv .venv` и `.venv/bin/python` в двух последующих командах. Эта зависимость нужна только для подключения из Python. Для запросов к БД в модулях используйте полные имена таблиц и параметры psycopg, например `conn.execute("SELECT name FROM assets.equipment WHERE id = %s", (equipment_id,))`.

## Изменения схемы и повторный запуск

Схему реестра после базовой версии 005 развивает Alembic (таблица public.alembic_version). Для базового SQL-исполнителя каждое изменение оформляйте новым файлом в `db/migrations/`, например `006_equipment_tags.sql`. Согласуйте номер с командой и выдайте `equipcare_app` права на новые объекты. Номер и суффикс определяют порядок. Исполнитель хранит SHA-256 применённых файлов в `public.schema_migration`, берёт транзакционную блокировку и откатывает отдельную миграцию при ошибке.

После получения новых миграций обновите образ и примените их к своему существующему тому.

```sh
docker compose up -d --build --wait
docker compose exec -T db equipcare-db migrate
```

Для остановки выполните `docker compose down`, для продолжения — `docker compose up -d --wait`. Том сохраняется. `docker compose ps` показывает состояние сервиса, `docker compose logs db` — сообщения запуска. Проверка `equipcare-db check` рассчитана на исходный демонабор, выполняет изменения в транзакции и завершает её откатом.

## Резервная копия

Для настроек по умолчанию сохраните архив PostgreSQL на компьютер двумя командами. Формат `-Fc` сохраняет структуру и данные. При своих именах владельца и базы подставьте значения из `.env`.

```sh
docker compose exec -T db pg_dump -U equipcare_owner -d equipcare -Fc -f /tmp/equipcare.dump
docker compose cp db:/tmp/equipcare.dump ./equipcare.dump
```

Для проверки восстановления используйте свободное имя отдельной базы в том же экземпляре PostgreSQL. Восстановление в новый экземпляр предполагает, что первый запуск EquipCare уже создал прикладную роль. Последняя команда рассчитана на архив с демонабором.

```sh
docker compose cp ./equipcare.dump db:/tmp/equipcare-restore.dump
docker compose exec -T db createdb -U equipcare_owner equipcare_restore
docker compose exec -T db pg_restore -U equipcare_owner -d equipcare_restore --single-transaction --exit-on-error /tmp/equipcare-restore.dump
docker compose exec -T -e POSTGRES_DB=equipcare_restore db equipcare-db check
```

Архив содержит метаданные вложений. После подключения файлового хранилища сохраняйте и его содержимое по ключам `core.attachment.storage_key`.

## Границы стартовой версии

Основной документ — расширенное Markdown-ТЗ в [каталоге исходных требований](docs/requirements/). Следующий срок считается от фактического завершения принятого ТО. Стартовая версия включает структуру данных, операции БД и демонстрационный сценарий. Аутентификация, проверки ролей и областей доступа на каждом запросе, экранные формы, подбор заданий по срокам, отправка внутренних уведомлений и хранение содержимого файлов относятся к Python-приложению. Демо-сотрудники служат авторами записей. Хеши паролей для их входа создаёт модуль аутентификации.
