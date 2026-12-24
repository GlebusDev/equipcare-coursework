import type { HistoryEvent } from '../../api/analytics';
import { formatDate } from '../planning/dates';

export const eventLabels = {
    fault: 'Неисправность',
    maintenance: 'Техническое обслуживание',
    repair: 'Ремонт',
};

const statuses: Record<string, string> = {
    reported: 'Открыта',
    confirmed: 'Подтверждена',
    resolved: 'Устранена',
    rejected: 'Отклонена',
    duplicate: 'Дубликат',
};

function Links({ event }: { event: HistoryEvent }) {
    if (event.kind === 'fault') {
        return <span className="ec-status">{statuses[event.fault_status ?? ''] ?? event.fault_status}</span>;
    }
    return (
        <div className="ec-links">
            {event.schedule_item_id && (
                <details>
                    <summary>План №{event.schedule_item_id}</summary>
                    {event.planned_on && <time>{formatDate(event.planned_on)} · </time>}
                    {event.schedule_title}
                    {event.original_due_on && event.original_due_on !== event.planned_on && (
                        <div>Перенесено с {formatDate(event.original_due_on)}</div>
                    )}
                </details>
            )}
            {event.fault_id && (
                <details>
                    <summary>Неисправность №{event.fault_id}</summary>
                    {event.fault_on && <time>{formatDate(event.fault_on)} · </time>}
                    {event.fault_description}
                    {event.linked_fault_status && (
                        <div>Статус · {statuses[event.linked_fault_status] ?? event.linked_fault_status}</div>
                    )}
                </details>
            )}
            {!event.schedule_item_id && !event.fault_id && <span>Без привязки</span>}
        </div>
    );
}

export default function HistoryTable({ events }: { events: HistoryEvent[] }) {
    return (
        <table className="ec-table" aria-label="История эксплуатации">
            <thead>
                <tr>
                    <th scope="col">Дата</th>
                    <th scope="col">Оборудование</th>
                    <th scope="col">Событие и описание</th>
                    <th scope="col">Статус или связи</th>
                </tr>
            </thead>
            <tbody>
                {events.map((event) => (
                    <tr key={event.kind + '-' + event.source_id}>
                        <td><time dateTime={event.event_on}>{formatDate(event.event_on)}</time></td>
                        <td>
                            <strong>{event.inventory_no}</strong>
                            <div className="ec-secondary">{event.equipment_name}</div>
                        </td>
                        <td>
                            <span className={'ec-badge ec-' + event.kind}>
                                {eventLabels[event.kind]} №{event.source_id}
                            </span>
                            <div className="ec-description">{event.description}</div>
                        </td>
                        <td><Links event={event} /></td>
                    </tr>
                ))}
            </tbody>
        </table>
    );
}
