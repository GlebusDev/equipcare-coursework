export type User = { id: number; name: string; roles: string[] };
export type Location = { id: number; name: string };
export type Machine = {
  id: number;
  inventory_no: string;
  name: string;
  model: string | null;
  location_id: number | null;
  location: string | null;
};
export type Part = { id: number; code: string; name: string; stock: number };
export type Card = Machine & { parts: Part[] };

export class ApiError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

export async function api<T>(
  path: string,
  method = "GET",
  data?: unknown,
  signal?: AbortSignal,
): Promise<T> {
  const response = await fetch("/api" + path, {
    method,
    signal,
    credentials: "same-origin",
    headers:
      data === undefined ? undefined : { "Content-Type": "application/json" },
    body: data === undefined ? undefined : JSON.stringify(data),
  });
  if (!response.ok) {
    const body = await response.json().catch(() => ({}));
    if (response.status === 401 && path !== "/auth/login")
      window.dispatchEvent(new Event("session-ended"));
    throw new ApiError(
      response.status,
      typeof body.detail === "string"
        ? body.detail
        : "Проверьте значения полей.",
    );
  }
  return response.status === 204 ? (undefined as T) : response.json();
}
export const message = (err: unknown) =>
  err instanceof Error ? err.message : "Не удалось выполнить запрос";
