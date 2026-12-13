import { Button, Table, Tag } from 'antd';
import type { TableColumnsType } from 'antd';
import type { Kind, ScheduleItem } from '../../api/planning';
import { formatDate } from './dates';

const kindNames: Record<Kind, string> = { maintenance: 'ТО', repair: 'Ремонт' };

type Props = {
    schedule: ScheduleItem[];
    busy: boolean;
    onMove: (item: ScheduleItem) => void;
};

export default function ScheduleTable({ schedule, busy, onMove }: Props) {
    const columns: TableColumnsType<ScheduleItem> = [
        {
            title: 'Дата',
            dataIndex: 'planned_on',
            render: (date: string) => formatDate(date),
        },
        {
            title: 'Оборудование',
            key: 'equipment',
            render: (_, item) => `${item.inventory_no} · ${item.equipment_name}`,
        },
        {
            title: 'Вид',
            dataIndex: 'kind',
            render: (kind: Kind) => kindNames[kind],
        },
        { title: 'Работа', dataIndex: 'title' },
        {
            title: 'Выполнение',
            dataIndex: 'completed',
            render: (completed: boolean) => (
                <Tag color={completed ? 'success' : 'default'}>
                    {completed ? 'Выполнено' : 'Запланировано'}
                </Tag>
            ),
        },
        {
            title: 'Действие',
            key: 'actions',
            render: (_, item) => !item.completed && (
                <Button size="small" disabled={busy} onClick={() => onMove(item)}>
                    Перенести
                </Button>
            ),
        },
    ];

    return (
        <Table<ScheduleItem>
            columns={columns}
            dataSource={schedule}
            loading={busy}
            locale={{ emptyText: 'За выбранный период работ нет.' }}
            pagination={false}
            rowKey="id"
            scroll={{ x: 'max-content' }}
            size="middle"
        />
    );
}
