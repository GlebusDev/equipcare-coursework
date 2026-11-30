"""Set passwords for existing workshop demo accounts from the local environment."""

import os

from sqlalchemy import create_engine, text

from .auth import hasher
from .database import database_url


def main():
    engine = create_engine(database_url(owner=True))
    with engine.begin() as conn:
        for login, key in (
            ("demo.assets", "DEMO_EDITOR_PASSWORD"),
            ("demo.tech", "DEMO_READER_PASSWORD"),
        ):
            password = os.environ[key]
            if len(password) < 12:
                raise ValueError(f"{key}: требуется минимум 12 символов")
            result = conn.execute(
                text("""
                UPDATE core.employee SET password_hash=:hash WHERE login=:login
            """),
                {"hash": hasher.hash(password), "login": login},
            )
            if result.rowcount != 1:
                raise RuntimeError(
                    "Сначала загрузите учебный цех командой equipcare-db demo"
                )
    engine.dispose()


if __name__ == "__main__":
    main()
