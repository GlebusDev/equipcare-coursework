import { useEffect, useState } from 'react';
import {
    analyticsApi, periodParams, type EventKind, type Report, type ReportQuery, type Schedule,
} from '../api/analytics';
import type { Equipment, Period } from '../api/planning';
import HistoryTable, { eventLabels } from '../features/analytics/HistoryTable';
import ControllerSchedule from '../features/analytics/ControllerSchedule';
import { dateInputValue, formatDate } from '../features/planning/dates';
import '../styles/analytics.css';

const indicators = [
    { field: 'faults', kind: 'fault', label: 'Зарегистрировано неисправностей' },
    { field: 'maintenance', kind: 'maintenance', label: 'Выполнено ТО' },
    { field: 'repairs', kind: 'repair', label: 'Выполнено ремонтов' },
] as const;

const params = new URLSearchParams(window.location.search);
const isSchedule = params.get('view') === 'schedule';
const kinds = indicators.filter(({ kind }) => !isSchedule || kind !== 'fault');
const title = isSchedule ? 'График ТОиР' : 'История эксплуатации';

function viewUrl(period: Period, schedule: boolean, kind?: EventKind) {
    const search = periodParams(period);
    if (schedule) search.set('view', 'schedule');
    if (kind) search.set('kind', kind);
    return '/analytics?' + search;
}

function initialPeriod(): Period {
    const now = new Date();
    const year = now.getFullYear();
    const month = now.getMonth();
    const rawId = params.get('equipment_id');
    const id = rawId && /^[0-9]+$/.test(rawId) ? Number(rawId) : 0;
    return {
        date_from: params.get('date_from') || dateInputValue(new Date(year, month, 1)),
        date_to: params.get('date_to') || dateInputValue(new Date(year, month + 1, 0)),
        // Ошибочная ссылка на объект не должна раскрывать сводку всего парка.
        equipment_id: rawId === null ? undefined : Number.isSafeInteger(id) ? id : 0,
    };
}

function message(error: unknown) {
    return error instanceof Error && !(error instanceof TypeError)
        ? error.message
        : 'Не удалось связаться с сервером. Проверьте подключение.';
}

export default function AnalyticsPage() {
    const [equipment, setEquipment] = useState<Equipment[] | null>(null);
    const [draft, setDraft] = useState<Period>(initialPeriod);
    const [query, setQuery] = useState<ReportQuery>(() => ({
        ...draft, limit: 20, offset: 0, kind: kinds.find(({ kind }) => kind === params.get('kind'))?.kind,
    }));
    const [report, setReport] = useState<Report | Schedule | null>(null);
    const [equipmentError, setEquipmentError] = useState('');
    const [reportError, setReportError] = useState('');
    const error = equipmentError || reportError;
    const [retry, setRetry] = useState(0);

    useEffect(() => {
        document.title = title + ' · EquipCare';
        const controller = new AbortController();
        const signal = controller.signal;
        setEquipmentError('');
        analyticsApi.equipment(signal)
            .then((items) => {
                if (!signal.aborted) setEquipment(items);
            })
            .catch((reason) => {
                if (!signal.aborted) setEquipmentError(message(reason));
            });
        return () => controller.abort();
    }, [retry]);

    useEffect(() => {
        const controller = new AbortController();
        const signal = controller.signal;
        setReport(null);
        setReportError('');
        analyticsApi.page(isSchedule ? 'schedule' : 'history', query, signal)
            .then((result) => {
                if (!signal.aborted) setReport(result);
            })
            .catch((reason) => {
                if (!signal.aborted) setReportError(message(reason));
            });
        return () => controller.abort();
    }, [query, retry]);

    const selected = equipment?.find((item) => item.id === query.equipment_id);
    const invalid = Boolean(draft.date_from && draft.date_to && draft.date_from > draft.date_to);
    function apply(period: Period, kind?: EventKind) {
        setQuery({ ...period, kind, offset: 0, limit: query.limit });
        window.history.replaceState(null, '', viewUrl(period, isSchedule, kind));
    }

    return (
        <main className="ec-analytics">
            <header className="ec-heading">
                <div>
                    <div className="ec-brand">EquipCare</div>
                    <h1>{title}</h1>
                </div>
                <a href={viewUrl(query, !isSchedule)}>{isSchedule ? 'История эксплуатации' : 'График ТОиР'}</a>
            </header>
            <form className="ec-filters" onSubmit={(event) => {
                event.preventDefault();
                if (invalid) return;
                apply(draft, query.kind);
            }}>
                <label>Оборудование
                    <select value={draft.equipment_id ?? ''} onChange={(event) =>
                        setDraft({ ...draft, equipment_id: Number(event.target.value) || undefined })}>
                        <option value="">Весь доступный парк</option>
                        {draft.equipment_id != null && !equipment?.some((item) => item.id === draft.equipment_id) && (
                            <option value={draft.equipment_id}>
                                {draft.equipment_id ? 'Оборудование №' + draft.equipment_id : 'Некорректный номер оборудования'}
                            </option>
                        )}
                        {equipment?.map((item) => (
                            <option key={item.id} value={item.id}>{item.inventory_no} · {item.name}</option>
                        ))}
                    </select>
                </label>
                <label>Начало периода
                    <input type="date" required value={draft.date_from} onChange={(event) =>
                        setDraft({ ...draft, date_from: event.target.value })} />
                </label>
                <label>Конец периода
                    <input type="date" required value={draft.date_to} onChange={(event) =>
                        setDraft({ ...draft, date_to: event.target.value })} />
                </label>
                <button className="ec-submit" type="submit" disabled={invalid}>Показать</button>
                {invalid && <div className="ec-error" role="alert">Начало периода позже окончания.</div>}
            </form>
            {error && (
                <div className="ec-empty" role="alert">
                    {error}
                    <button onClick={() => setRetry(retry + 1)}>Повторить</button>
                </div>
            )}
            {(!report || !equipment) && !error && <div className="ec-empty" role="status">Загрузка отчета…</div>}
            {report && equipment && !error && (
                <>
                    <h2 className="ec-scope">
                        {selected ? selected.inventory_no + ' · ' + selected.name
                            : query.equipment_id ? 'Оборудование №' + query.equipment_id : 'Весь доступный парк'}
                        <span>{formatDate(query.date_from)} – {formatDate(query.date_to)}</span>
                    </h2>
                    {'summary' in report && <section className="ec-metrics" aria-label="Сводка за период">
                        {indicators.map(({ field, kind, label }) => (
                            <button key={field} className={'ec-metric ec-' + kind}
                                aria-pressed={query.kind === kind}
                                onClick={() => apply(query, query.kind === kind ? undefined : kind)}>
                                <span>{label}</span>
                                <strong>{report.summary[field]}</strong>
                            </button>
                        ))}
                    </section>}
                    <section className="ec-events">
                        <div className="ec-toolbar">
                            <h2>{isSchedule ? 'Работы по плановой дате' : 'События'} <span>{report.total}</span></h2>
                            <select aria-label={isSchedule ? 'Вид работы' : 'Вид события'} value={query.kind ?? ''}
                                onChange={(event) => apply(query, (event.target.value || undefined) as EventKind | undefined)}>
                                <option value="">{isSchedule ? 'Все виды работ' : 'Все виды событий'}</option>
                                {kinds.map(({ kind }) => (
                                    <option key={kind} value={kind}>{eventLabels[kind]}</option>
                                ))}
                            </select>
                        </div>
                        {report.items.length === 0 ? (
                            <div className="ec-empty">
                                {!equipment.length ? 'Нет доступного оборудования.'
                                    : isSchedule ? 'За выбранный период плановых работ по фильтру нет.'
                                        : 'За выбранный период событий по фильтру нет.'}
                            </div>
                        ) : 'summary' in report ? (
                            <HistoryTable events={report.items} />
                        ) : (
                            <ControllerSchedule items={report.items} />
                        )}
                        {(report.total > query.limit || query.offset > 0) && (
                            <nav className="ec-pages" aria-label={isSchedule ? 'Страницы графика' : 'Страницы истории'}>
                                <button disabled={!query.offset} onClick={() =>
                                    setQuery({ ...query, offset: query.offset - query.limit })}>Назад</button>
                                <span>Страница {1 + query.offset / query.limit}</span>
                                <button disabled={query.offset + query.limit >= report.total} onClick={() =>
                                    setQuery({ ...query, offset: query.offset + query.limit })}>Далее</button>
                            </nav>
                        )}
                    </section>
                </>
            )}
        </main>
    );
}
