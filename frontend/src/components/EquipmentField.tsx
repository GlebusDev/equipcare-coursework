import { Form, Select } from 'antd';
import type { Equipment } from '../api/planning';

type Props = { equipment: Equipment[]; required?: boolean };

export default function EquipmentField({ equipment, required = false }: Props) {
    return (
        <Form.Item
            name="equipment_id"
            label="Оборудование"
            rules={required ? [{ required: true, message: 'Выберите оборудование.' }] : []}
        >
            <Select<number>
                allowClear={!required}
                placeholder={required ? 'Выберите оборудование' : 'Всё оборудование'}
                options={equipment.map(({ id, inventory_no, name }) => ({
                    value: id,
                    label: `${inventory_no} · ${name}`,
                }))}
            />
        </Form.Item>
    );
}
