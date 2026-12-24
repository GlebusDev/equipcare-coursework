"""Задать первый пароль учебной учетной записи demo.control."""

from getpass import getpass

from argon2 import PasswordHasher
from sqlalchemy import text

from .app.db.session import SessionFactory


def main() -> None:
    password = getpass("Новый пароль demo.control: ")
    if len(password) < 12 or not password.isascii():
        raise SystemExit("Для HTTP Basic введите от 12 символов ASCII.")
    if password != getpass("Повторите пароль: "):
        raise SystemExit("Пароли не совпадают.")
    statement = text("""
        UPDATE core.employee
        SET password_hash = :encoded
        WHERE login = 'demo.control' AND active AND password_hash IS NULL
          AND EXISTS (
              SELECT 1 FROM core.employee_role r
              WHERE r.employee_id = employee.id AND r.role_code = 'controller'
          )
        RETURNING id
    """)
    with SessionFactory.begin() as session:
        controller = session.scalar(
            statement, {"encoded": PasswordHasher().hash(password)}
        )
        if controller is None:
            raise SystemExit(
                "Учетная запись не найдена, отключена, лишена роли "
                "или уже имеет пароль. Данные не изменены."
            )
    print("Пароль demo.control установлен.")


if __name__ == "__main__":
    main()
