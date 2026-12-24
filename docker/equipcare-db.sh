#!/usr/bin/env bash
set -euo pipefail
export PGUSER="$POSTGRES_USER" PGDATABASE="$POSTGRES_DB" PGCLIENTENCODING=UTF8
sql=(psql -X --set=ON_ERROR_STOP=1)
root=/opt/equipcare/db

case "${1:-}" in
  migrate)
    for file in "$root"/migrations/[0-9][0-9][0-9]_*.sql; do
      name=$(basename "$file")
      digest=$(sha256sum "$file")
      "${sql[@]}" -v name="$name" -v digest="${digest%% *}" -v file="$file" <<'SQL'
BEGIN;
SELECT pg_advisory_xact_lock(294791002);
CREATE TABLE IF NOT EXISTS public.schema_migration (
    name text PRIMARY KEY,
    sha256 text NOT NULL,
    applied_at timestamptz NOT NULL DEFAULT now()
);
SELECT EXISTS (SELECT FROM public.schema_migration WHERE name = :'name') AS applied,
       EXISTS (SELECT FROM public.schema_migration WHERE name = :'name' AND sha256 <> :'digest') AS changed
\gset
\if :changed
    \echo Файл применённой миграции изменён: :name
    DO $$ BEGIN RAISE EXCEPTION 'Добавьте изменение в новую миграцию'; END $$;
\endif
\if :applied
    \echo Уже применена :name
\else
    \echo Применяется :name
    \i :file
    INSERT INTO public.schema_migration (name, sha256) VALUES (:'name', :'digest');
\endif
COMMIT;
SQL
    done
    ;;
  demo)  exec "${sql[@]}" -f "$root/demo.sql" ;;
  demo-analytics) exec "${sql[@]}" -f "$root/demo_analytics.sql" ;;
  check) exec "${sql[@]}" -f "$root/check.sql" ;;
  sql)   exec "${sql[@]}" ;;
  *) echo "equipcare-db {migrate|demo|demo-analytics|check|sql}" >&2; exit 2 ;;
esac
