import { useState, type FormEvent, type ReactNode } from "react";
import { api, message, type Location, type Machine, type Part } from "./api";

function Form({
  title,
  submit,
  cancel,
  children,
}: {
  title: string;
  submit: () => Promise<void>;
  cancel: () => void;
  children: ReactNode;
}) {
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  async function save(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      await submit();
    } catch (err) {
      setError(message(err));
    } finally {
      setBusy(false);
    }
  }
  return (
    <form className="panel form" onSubmit={save}>
      <h2>{title}</h2>
      {children}
      {error && (
        <p className="error" role="alert">
          {error}
        </p>
      )}
      <div className="actions">
        <button disabled={busy}>Сохранить</button>
        <button type="button" className="neutral" onClick={cancel}>
          Отмена
        </button>
      </div>
    </form>
  );
}

type Done = { done: (id: number) => void; cancel: () => void };
export function MachineForm({
  item,
  places,
  done,
  cancel,
}: Done & { item?: Machine; places: Location[] }) {
  const [number, setNumber] = useState(item?.inventory_no ?? "");
  const [name, setName] = useState(item?.name ?? "");
  const [model, setModel] = useState(item?.model ?? "");
  const [place, setPlace] = useState(item?.location_id?.toString() ?? "");
  const [newPlace, setNewPlace] = useState("");
  const [reason, setReason] = useState("");
  async function submit() {
    const body = {
      inventory_no: number,
      name,
      model: model.trim() || null,
      location_id: place === "new" ? null : Number(place),
      new_location: place === "new" ? newPlace : null,
      reason: reason.trim() || null,
    };
    const saved = await api<{ id: number }>(
      item ? "/equipment/" + item.id : "/equipment",
      item ? "PUT" : "POST",
      body,
    );
    done(saved.id);
  }
  return (
    <Form
      title={item ? "Редактирование карточки" : "Новое оборудование"}
      submit={submit}
      cancel={cancel}
    >
      <label>
        Инвентарный номер
        <input
          required
          maxLength={250}
          value={number}
          onChange={(e) => setNumber(e.target.value)}
        />
      </label>
      <label>
        Наименование
        <input
          required
          maxLength={250}
          value={name}
          onChange={(e) => setName(e.target.value)}
        />
      </label>
      <label>
        Модель
        <input
          maxLength={250}
          value={model}
          onChange={(e) => setModel(e.target.value)}
        />
      </label>
      <label>
        Место установки
        <select
          required
          value={place}
          onChange={(e) => setPlace(e.target.value)}
        >
          <option value="">Выбрать место</option>
          {places.map((l) => (
            <option key={l.id} value={l.id}>
              {l.name}
            </option>
          ))}
          <option value="new">Добавить место…</option>
        </select>
      </label>
      {place === "new" && (
        <label>
          Название места
          <input
            required
            maxLength={250}
            value={newPlace}
            onChange={(e) => setNewPlace(e.target.value)}
          />
        </label>
      )}
      {item && place !== String(item.location_id) && (
        <label>
          Причина перемещения при простое
          <input value={reason} onChange={(e) => setReason(e.target.value)} />
        </label>
      )}
    </Form>
  );
}

export function PartForm({ item, done, cancel }: Done & { item?: Part }) {
  const [code, setCode] = useState(item?.code ?? "");
  const [name, setName] = useState(item?.name ?? "");
  const [stock, setStock] = useState(item?.stock.toString() ?? "0");
  async function submit() {
    const saved = await api<{ id: number }>(
      item ? "/parts/" + item.id : "/parts",
      item ? "PUT" : "POST",
      { code, name, stock: Number(stock) },
    );
    done(saved.id);
  }
  return (
    <Form
      title={item ? "Редактирование комплектующей" : "Новая комплектующая"}
      submit={submit}
      cancel={cancel}
    >
      <label>
        Код
        <input
          required
          maxLength={250}
          value={code}
          onChange={(e) => setCode(e.target.value)}
        />
      </label>
      <label>
        Наименование
        <input
          required
          maxLength={250}
          value={name}
          onChange={(e) => setName(e.target.value)}
        />
      </label>
      <label>
        Остаток, шт.
        <input
          type="number"
          required
          min="0"
          max="2147483647"
          step="1"
          value={stock}
          onChange={(e) => setStock(e.target.value)}
        />
      </label>
    </Form>
  );
}
