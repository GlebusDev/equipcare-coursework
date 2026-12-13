export type Equipment = { id: number; inventory_no: string; name: string };

export type RuleInput = {
    equipment_id: number;
    title: string;
    first_due_on: string;
    interval_days: number;
};

export type Rule = RuleInput & { id: number };
export type Kind = 'maintenance' | 'repair';

export type ScheduleItem = {
    id: number;
    equipment_id: number;
    inventory_no: string;
    equipment_name: string;
    kind: Kind;
    title: string;
    original_due_on: string | null;
    planned_on: string;
    revision: number;
    completed: boolean;
};

export type Period = { date_from: string; date_to: string; equipment_id?: number };
export type Filters = Period & { kind?: Kind };
export type RepairInput = { equipment_id: number; title: string; planned_on: string };
export type MoveInput = { planned_on: string; reason: string };

export class RequestError extends Error {
    constructor(public status: number, message: string) {
        super(message);
    }
}

async function request<T>(path: string, method = 'GET', body?: object): Promise<T> {
    const response = await fetch(`/api/planning${path}`, {
        method,
        ...(body && {
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify(body),
        }),
    });
    if (!response.ok) {
        const data = await response.json().catch(() => null);
        const message = typeof data?.detail === 'string' ? data.detail : null;
        const fallback = response.status === 422
            ? 'Проверьте поля формы.'
            : `Ошибка сервера (${response.status}).`;
        throw new RequestError(response.status, message ?? fallback);
    }
    return response.json();
}

export const planningApi = {
    equipment: () => request<Equipment[]>('/equipment'),
    rules: () => request<Rule[]>('/rules'),
    addRule: (body: RuleInput) => request<Rule>('/rules', 'POST', body),
    generate: (body: Period) => request<{ created_count: number }>('/schedule/generate', 'POST', body),
    schedule: (filters: Filters) => {
        const query = new URLSearchParams({ date_from: filters.date_from, date_to: filters.date_to });
        if (filters.equipment_id) query.set('equipment_id', String(filters.equipment_id));
        if (filters.kind) query.set('kind', filters.kind);
        return request<ScheduleItem[]>(`/schedule?${query}`);
    },
    addRepair: (body: RepairInput) => request<ScheduleItem>('/schedule/repairs', 'POST', body),
    move: (id: number, body: MoveInput & { revision: number }) => (
        request<ScheduleItem>(`/schedule/${id}/reschedule`, 'PATCH', body)
    ),
};
