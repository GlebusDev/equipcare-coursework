from collections.abc import Mapping


class ApplicationError(Exception):
    status_code = 500

    def __init__(
        self,
        code: str,
        message: str,
        *,
        headers: Mapping[str, str] | None = None,
    ) -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.headers = headers


class NotFoundError(ApplicationError):
    status_code = 404


class BadRequestError(ApplicationError):
    status_code = 400


class ConflictError(ApplicationError):
    status_code = 409


class UnauthorizedError(ApplicationError):
    status_code = 401


class ForbiddenError(ApplicationError):
    status_code = 403


class ServiceUnavailableError(ApplicationError):
    status_code = 503
