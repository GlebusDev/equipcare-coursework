import { Alert, Button, Card, Form, Input, InputNumber, Select, Space, Typography } from 'antd';
import { useEffect, useState } from 'react';
import {
    planningApi,
    RequestError,
    type Equipment,
    type Filters,
    type Kind,
    type MoveInput,
    type RepairInput,
    type Rule,
    type RuleInput,
    type ScheduleItem,
} from '../api/planning';
import EquipmentField from '../components/EquipmentField';
import { dateInputValue, formatDate } from '../features/planning/dates';
import ScheduleTable from '../features/planning/ScheduleTable';

const today = new Date();
const todayValue = dateInputValue(today);
const currentMonth = {
    date_from: dateInputValue(new Date(today.getFullYear(), today.getMonth(), 1)),
    date_to: dateInputValue(new Date(today.getFullYear(), today.getMonth() + 1, 0)),
};

function readError(error: unknown) {
    return error instanceof RequestError ? error.message : 'Не удалось связаться с сервером.';
}

export default function PlanningPage() {
    const [equipment, setEquipment] = useState<Equipment[]>([]);
    const [rules, setRules] = useState<Rule[]>([]);
    const [schedule, setSchedule] = useState<ScheduleItem[]>([]);
    const [shownFilters, setShownFilters] = useState<Filters>(currentMonth);
    const [moving, setMoving] = useState<ScheduleItem | null>(null);
    const [busy, setBusy] = useState(true);
    const [error, setError] = useState('');
    const [message, setMessage] = useState('');
    const [ruleForm] = Form.useForm<RuleInput>();
    const [repairForm] = Form.useForm<RepairInput>();
    const [filterForm] = Form.useForm<Filters>();

    useEffect(() => {
        Promise.all([planningApi.equipment(), planningApi.rules(), planningApi.schedule(currentMonth)])
            .then(([items, loadedRules, loadedSchedule]) => {
                setEquipment(items);
                setRules(loadedRules);
                setSchedule(loadedSchedule);
            })
            .catch((failure) => setError(readError(failure)))
            .finally(() => setBusy(false));
    }, []);

    async function run(task: () => Promise<void>) {
        setBusy(true);
        setError('');
        setMessage('');
        try {
            await task();
        } catch (failure) {
            setError(readError(failure));
        } finally {
            setBusy(false);
        }
    }

    function addRule(values: RuleInput) {
        void run(async () => {
            const rule = await planningApi.addRule(values);
            setRules((previous) => [...previous, rule]);
            setMessage('Правило ТО добавлено. Сформируйте график за нужный период.');
            ruleForm.resetFields();
        });
    }

    function addRepair(values: RepairInput) {
        void run(async () => {
            await planningApi.addRepair(values);
            setMessage(`Ремонт добавлен на ${formatDate(values.planned_on)}.`);
            repairForm.resetFields();
            setSchedule(await planningApi.schedule(shownFilters));
        });
    }

    function applyFilters(filters: Filters, generate = false) {
        void run(async () => {
            if (generate) {
                const { date_from, date_to, equipment_id } = filters;
                const result = await planningApi.generate({ date_from, date_to, equipment_id });
                setMessage(`Новых записей ТО: ${result.created_count}.`);
            }
            setSchedule(await planningApi.schedule(filters));
            setShownFilters(filters);
            setMoving(null);
        });
    }

    async function generateSchedule() {
        const values = await filterForm.validateFields().catch(() => null);
        if (values) applyFilters(values, true);
    }

    function moveItem(values: MoveInput) {
        if (!moving) return;
        void run(async () => {
            try {
                await planningApi.move(moving.id, { ...values, revision: moving.revision });
            } catch (failure) {
                if (failure instanceof RequestError && failure.status === 409) {
                    setMoving(null);
                    throw new RequestError(
                        409,
                        `${failure.message} Нажмите «Показать», чтобы обновить график.`,
                    );
                }
                throw failure;
            }
            setMoving(null);
            setMessage(`Работа перенесена на ${formatDate(values.planned_on)}.`);
            setSchedule(await planningApi.schedule(shownFilters));
        });
    }

    const equipmentNames = new Map(equipment.map((item) => [item.id, item.inventory_no]));

    return (
        <main className="planning">
            <header className="planning__heading">
                <Typography.Title className="planning__title">График ТОиР</Typography.Title>
                <a href="/analytics">История и аналитика ↗</a>
            </header>
            {error && <Alert type="error" title={error} showIcon />}
            {message && <Alert type="success" title={message} showIcon />}

            <div className="planning__panels">
                <section>
                    <Card title={<h2 className="planning__card-title">Правила ТО</h2>}>
                        <Form<RuleInput>
                            disabled={busy}
                            form={ruleForm}
                            initialValues={{ first_due_on: todayValue }}
                            layout="vertical"
                            name="maintenance"
                            onFinish={addRule}
                        >
                            <EquipmentField equipment={equipment} required />
                            <Form.Item
                                label="Наименование"
                                name="title"
                                rules={[{ required: true, whitespace: true, message: 'Укажите наименование.' }]}
                            >
                                <Input maxLength={250} />
                            </Form.Item>
                            <div className="planning__fields">
                                <Form.Item
                                    label="Первое ТО"
                                    name="first_due_on"
                                    rules={[{ required: true, message: 'Укажите дату первого ТО.' }]}
                                >
                                    <Input type="date" />
                                </Form.Item>
                                <Form.Item
                                    label="Интервал, дней"
                                    name="interval_days"
                                    rules={[{
                                        required: true,
                                        type: 'integer',
                                        min: 1,
                                        max: 2147483647,
                                        message: 'Укажите положительный целый интервал.',
                                    }]}
                                >
                                    <InputNumber changeOnBlur={false} min={1} max={2147483647} />
                                </Form.Item>
                            </div>
                            <Button disabled={busy || !equipment.length} htmlType="submit" type="primary">
                                Добавить правило
                            </Button>
                        </Form>
                        {rules.length > 0 && (
                            <ul className="planning__rules">
                                {rules.map((rule) => (
                                    <li key={rule.id}>
                                        {equipmentNames.get(rule.equipment_id) ?? `Объект ${rule.equipment_id}`}
                                        {` · ${rule.title} · ${formatDate(rule.first_due_on)}`}
                                        {` · интервал ${rule.interval_days} дн.`}
                                    </li>
                                ))}
                            </ul>
                        )}
                    </Card>
                </section>

                <section>
                    <Card title={<h2 className="planning__card-title">Плановый ремонт</h2>}>
                        <Form<RepairInput>
                            disabled={busy}
                            form={repairForm}
                            initialValues={{ planned_on: todayValue }}
                            layout="vertical"
                            name="repair"
                            onFinish={addRepair}
                        >
                            <EquipmentField equipment={equipment} required />
                            <Form.Item
                                label="Наименование"
                                name="title"
                                rules={[{ required: true, whitespace: true, message: 'Укажите наименование.' }]}
                            >
                                <Input maxLength={250} />
                            </Form.Item>
                            <Form.Item
                                label="Плановая дата"
                                name="planned_on"
                                rules={[{ required: true, message: 'Укажите плановую дату.' }]}
                            >
                                <Input type="date" />
                            </Form.Item>
                            <Button disabled={busy || !equipment.length} htmlType="submit" type="primary">
                                Добавить ремонт
                            </Button>
                        </Form>
                    </Card>
                </section>
            </div>

            {!busy && !error && !equipment.length && (
                <Alert type="info" title="В реестре пока нет оборудования." showIcon />
            )}

            <section className="planning__schedule">
                <Card title={<h2 className="planning__card-title">Работы</h2>}>
                    <Form<Filters>
                        className="planning__filters"
                        disabled={busy}
                        form={filterForm}
                        initialValues={currentMonth}
                        layout="vertical"
                        name="schedule"
                        onFinish={(filters) => applyFilters(filters)}
                    >
                        <Form.Item
                            label="С"
                            name="date_from"
                            rules={[{ required: true, message: 'Укажите начало периода.' }]}
                        >
                            <Input type="date" />
                        </Form.Item>
                        <Form.Item
                            label="По"
                            name="date_to"
                            rules={[{ required: true, message: 'Укажите конец периода.' }]}
                        >
                            <Input type="date" />
                        </Form.Item>
                        <EquipmentField equipment={equipment} />
                        <Form.Item label="Вид работы" name="kind">
                            <Select<Kind>
                                allowClear
                                options={[
                                    { value: 'maintenance', label: 'ТО' },
                                    { value: 'repair', label: 'Ремонт' },
                                ]}
                                placeholder="Все виды"
                            />
                        </Form.Item>
                        <Space className="planning__filter-actions" wrap>
                            <Button htmlType="submit">Показать</Button>
                            <Button disabled={busy || !rules.length} onClick={generateSchedule} type="primary">
                                Сформировать ТО
                            </Button>
                        </Space>
                    </Form>

                    {moving && (
                        <Form<MoveInput>
                            className="planning__move"
                            disabled={busy}
                            initialValues={{ planned_on: moving.planned_on }}
                            key={moving.id}
                            layout="vertical"
                            name="reschedule"
                            onFinish={moveItem}
                        >
                            <h3 className="planning__card-title">{`Перенос работы «${moving.title}»`}</h3>
                            <Form.Item
                                label="Новая дата"
                                name="planned_on"
                                rules={[{ required: true, message: 'Укажите новую дату.' }]}
                            >
                                <Input type="date" />
                            </Form.Item>
                            <Form.Item
                                label="Причина"
                                name="reason"
                                rules={[{ required: true, whitespace: true, message: 'Укажите причину.' }]}
                            >
                                <Input maxLength={500} />
                            </Form.Item>
                            <Space wrap>
                                <Button htmlType="submit" type="primary">Сохранить перенос</Button>
                                <Button onClick={() => setMoving(null)}>Отмена</Button>
                            </Space>
                        </Form>
                    )}

                    <ScheduleTable busy={busy} onMove={setMoving} schedule={schedule} />
                </Card>
            </section>
        </main>
    );
}
