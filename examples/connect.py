from pathlib import Path
import os

import psycopg
from dotenv import load_dotenv


def main() -> None:
    load_dotenv(Path(__file__).resolve().parents[1] / ".env")
    with psycopg.connect(
        host=os.getenv("DB_HOST", "127.0.0.1"),
        port=os.getenv("DB_PORT", "5432"),
        dbname=os.getenv("POSTGRES_DB", "equipcare"),
        user="equipcare_app",
        password=os.environ["APP_DB_PASSWORD"],
    ) as conn:
        print("База:", conn.execute("SELECT current_database()").fetchone()[0])
        query = """
            SELECT inventory_no, name
            FROM assets.equipment
            ORDER BY inventory_no
            LIMIT 10
        """
        for inventory_no, name in conn.execute(query):
            print(f"{inventory_no} — {name}")


if __name__ == "__main__":
    main()
