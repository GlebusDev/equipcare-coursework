import type { Equipment, Kind, Period, ScheduleItem } from './planning';

export type EventKind = Kind | 'fault';
export type ReportQuery = Period & {
    kind?: EventKind;
    offset: number;
    limit: number;
};

export type HistoryEvent = {
    equipment_id: number;
    inventory_no: string;
    equipment_name: string;
    event_on: string;
    kind: EventKind;
    source_id: number;
    description: string;
    fault_status: string | null;
    schedule_item_id: number | null;
    schedule_title: string | null;
    planned_on: string | null;
    original_due_on: string | null;
    fault_id: number | null;
    fault_description: string | null;
    fault_on: string | null;
    linked_fault_status: string | null;
};

export type Report = {
    summary: { faults: number; maintenance: number; repairs: number };
    total: number;
    items: HistoryEvent[];
};

export type PlannedWork = Omit<ScheduleItem, 'revision' | 'completed'> & {
    work_id: number | null;
    performed_on: string | null;
};

export type Schedule = { total: number; items: PlannedWork[] };

export function periodParams(period: Period) {
    const params = new URLSearchParams({ date_from: period.date_from, date_to: period.date_to });
    if (period.equipment_id != null) params.set('equipment_id', String(period.equipment_id));
    return params;
}

async function read<T>(path: string, signal: AbortSignal): Promise<T> {
    const response = await fetch('/api/analytics/' + path, { signal, cache: 'no-store' });
    if (!response.ok) {
        const messages: Record<number, string> = {
            401: 'Для просмотра отчета войдите в систему.',
            403: 'Для просмотра отчета нужны права руководителя ремонтной службы.',
            404: 'Оборудование не найдено или недоступно.',
            422: 'Проверьте оборудование и границы периода.',
        };
        throw new Error(messages[response.status] ?? 'Не удалось получить данные отчета.');
    }
    return response.json();
}

export const analyticsApi = {
    equipment: (signal: AbortSignal) => read<Equipment[]>('equipment', signal),
    page: (view: 'history' | 'schedule', query: ReportQuery, signal: AbortSignal) => {
        const params = periodParams(query);
        params.set('limit', String(query.limit));
        params.set('offset', String(query.offset));
        if (query.kind) params.set('kind', query.kind);
        return read<Report | Schedule>(view + '?' + params, signal);
    },
};
