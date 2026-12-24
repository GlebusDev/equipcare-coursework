import type { PlannedWork } from '../../api/analytics';
import { formatDate } from '../planning/dates';
import { eventLabels } from './HistoryTable';

export default function ControllerSchedule({ items }: { items: PlannedWork[] }) {
    return (
        <table className="ec-table" aria-label="График ТОиР">
            <thead>
                <tr>
                    <th scope="col">По плану</th>
                    <th scope="col">Оборудование</th>
                    <th scope="col">Плановая работа</th>
                    <th scope="col">Выполнение</th>
                </tr>
            </thead>
            <tbody>
                {items.map((item) => (
                    <tr key={item.id}>
                        <td>
                            <time dateTime={item.planned_on}>{formatDate(item.planned_on)}</time>
                        </td>
                        <td>
                            <strong>{item.inventory_no}</strong>
                            <div className="ec-secondary">{item.equipment_name}</div>
                        </td>
                        <td>
                            <span className={'ec-badge ec-' + item.kind}>
                                {eventLabels[item.kind]} · План №{item.id}
                            </span>
                            <div className="ec-description">{item.title}</div>
                            {item.original_due_on && item.original_due_on !== item.planned_on && (
                                <div className="ec-secondary">Перенесено с {formatDate(item.original_due_on)}</div>
                            )}
                        </td>
                        <td>
                            {item.performed_on ? (
                                <>
                                    Выполнено <time dateTime={item.performed_on}>{formatDate(item.performed_on)}</time>
                                    <div className="ec-secondary">Работа №{item.work_id}</div>
                                </>
                            ) : 'Не выполнено'}
                        </td>
                    </tr>
                ))}
            </tbody>
        </table>
    );
}
