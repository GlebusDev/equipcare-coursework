import { useEffect, useState, type FormEvent } from "react";
import { createRoot } from "react-dom/client";
import {
  api,
  ApiError,
  message,
  type Card,
  type Location,
  type Machine,
  type Part,
  type User,
} from "./api";
import { MachineForm, PartForm } from "./forms";
import "./style.css";

function Brand() {
  return (
    <div className="brand">
      <span className="mark" aria-hidden="true">
        E
      </span>
      EquipCare
    </div>
  );
}

function Login({ entered }: { entered: (u: User) => void }) {
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);
  async function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const fields = new FormData(e.currentTarget);
    setBusy(true);
    setError("");
    try {
      await api("/auth/login", "POST", Object.fromEntries(fields));
      entered(await api<User>("/auth/me"));
    } catch (err) {
      setError(message(err));
    } finally {
      setBusy(false);
    }
  }
  return (
    <main className="login">
      <Brand />
      <form className="panel form" onSubmit={submit}>
        <h1>Вход в реестр</h1>
        <label>
          Логин
          <input required name="login" autoComplete="username" autoFocus />
        </label>
        <label>
          Пароль
          <input
            required
            name="password"
            type="password"
            autoComplete="current-password"
          />
        </label>
        {error && (
          <p role="alert" className="error">
            {error}
          </p>
        )}
        <button disabled={busy}>Войти</button>
      </form>
    </main>
  );
}

function Details({
  card,
  parts,
  editable,
  edit,
  refresh,
}: {
  card: Card;
  parts: Part[];
  editable: boolean;
  edit: () => void;
  refresh: () => void;
}) {
  const [selected, setSelected] = useState("");
  const [error, setError] = useState("");
  const options = parts.filter(
    (p) => !card.parts.some((link) => link.id === p.id),
  );
  async function change(id: number, method: string) {
    try {
      await api("/equipment/" + card.id + "/parts/" + id, method);
      setSelected("");
      setError("");
      refresh();
    } catch (err) {
      setError(message(err));
    }
  }
  return (
    <aside className="panel details">
      <div className="eyebrow">{card.inventory_no}</div>
      <h2>{card.name}</h2>
      <dl>
        <dt>Место установки</dt>
        <dd>{card.location ?? "—"}</dd>
        <dt>Модель</dt>
        <dd>{card.model ?? "—"}</dd>
      </dl>
      {editable && (
        <button className="neutral" onClick={edit}>
          Редактировать карточку
        </button>
      )}
      <hr />
      <h3>Связанные комплектующие</h3>
      {card.parts.length === 0 && <p>Комплектующие пока не привязаны.</p>}
      {card.parts.map((p) => (
        <div key={p.id} className="linked">
          <div>
            <small>{p.code}</small>
            <strong>{p.name}</strong>
          </div>
          <span>{p.stock} шт.</span>
          {editable && (
            <button
              className="link"
              onClick={() => change(p.id, "DELETE")}
              aria-label={"Отвязать " + p.name}
            >
              Отвязать
            </button>
          )}
        </div>
      ))}
      {editable && options.length > 0 && (
        <div className="attach">
          <label>
            Комплектующая
            <select
              aria-label="Комплектующая"
              value={selected}
              onChange={(e) => setSelected(e.target.value)}
            >
              <option value="">Выбрать позицию</option>
              {options.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.code} · {p.name}
                </option>
              ))}
            </select>
          </label>
          <button
            disabled={!selected}
            onClick={() => change(Number(selected), "PUT")}
          >
            Привязать
          </button>
        </div>
      )}
      {error && (
        <p role="alert" className="error">
          {error}
        </p>
      )}
    </aside>
  );
}

type Editing =
  | { kind: "machine"; item?: Machine }
  | { kind: "part"; item?: Part };
function Registry({ user, exit }: { user: User; exit: () => void }) {
  const [tab, setTab] = useState<"machines" | "parts">("machines");
  const [machines, setMachines] = useState<Machine[]>([]);
  const [parts, setParts] = useState<Part[]>([]);
  const [places, setPlaces] = useState<Location[]>([]);
  const [q, setQ] = useState("");
  const [place, setPlace] = useState("");
  const [selected, setSelected] = useState<number | null>(null);
  const [card, setCard] = useState<Card | null>(null);
  const [editing, setEditing] = useState<Editing | null>(null);
  const [revision, bump] = useState(0);
  const [error, setError] = useState("");
  const [loaded, setLoaded] = useState(false);
  const editable = user.roles.includes("asset_specialist");
  const refresh = () => bump((v) => v + 1);
  useEffect(() => {
    const events = new EventSource("/api/events");
    events.addEventListener("ready", refresh);
    events.addEventListener("registry", refresh);
    events.addEventListener("expired", () =>
      window.dispatchEvent(new Event("session-ended")),
    );
    return () => events.close();
  }, []);
  useEffect(() => {
    const ac = new AbortController();
    const params = new URLSearchParams({ q });
    if (place) params.set("location_id", place);
    Promise.all([
      api<Machine[]>("/equipment?" + params, "GET", undefined, ac.signal),
      api<Part[]>("/parts", "GET", undefined, ac.signal),
      api<Location[]>("/locations", "GET", undefined, ac.signal),
    ])
      .then(([m, p, l]) => {
        setMachines(m);
        setParts(p);
        setPlaces(l);
        setError("");
        setLoaded(true);
        setSelected((old) =>
          m.some((x) => x.id === old) ? old : (m[0]?.id ?? null),
        );
      })
      .catch((err) => {
        if (!ac.signal.aborted) setError(message(err));
      });
    return () => ac.abort();
  }, [q, place, revision]);
  useEffect(() => {
    const ac = new AbortController();
    if (selected !== null)
      api<Card>("/equipment/" + selected, "GET", undefined, ac.signal)
        .then(setCard)
        .catch((err) => {
          if (!ac.signal.aborted) {
            setCard(null);
            setError(message(err));
          }
        });
    return () => ac.abort();
  }, [selected, revision]);
  const machinesTab = tab === "machines";
  function switchTab(next: typeof tab) {
    setTab(next);
    setEditing(null);
  }
  return (
    <>
      <header>
        <Brand />
        <div className="account">
          <span>{user.name}</span>
          <button
            className="link"
            onClick={async () => {
              try {
                await api("/auth/logout", "POST");
                exit();
              } catch (err) {
                setError(message(err));
              }
            }}
          >
            Выйти
          </button>
        </div>
      </header>
      <main className="workspace">
        <nav aria-label="Разделы реестра">
          <button
            aria-pressed={machinesTab}
            onClick={() => switchTab("machines")}
          >
            Оборудование
          </button>
          <button
            aria-pressed={!machinesTab}
            onClick={() => switchTab("parts")}
          >
            Комплектующие
          </button>
        </nav>
        <div className="heading">
          <h1>
            {machinesTab ? "Реестр оборудования" : "Справочник комплектующих"}
          </h1>
          {editable && (
            <button
              onClick={() =>
                setEditing({ kind: machinesTab ? "machine" : "part" })
              }
            >
              {machinesTab ? "Добавить оборудование" : "Добавить комплектующую"}
            </button>
          )}
        </div>
        {error && (
          <p className="error" role="alert">
            {error}
          </p>
        )}
        <div className={"layout " + (!editing && !machinesTab ? "wide" : "")}>
          <section className="panel listing">
            {machinesTab && (
              <div className="filters">
                <label>
                  Поиск
                  <input
                    type="search"
                    value={q}
                    onChange={(e) => setQ(e.target.value)}
                    placeholder="Номер или наименование"
                  />
                </label>
                <label>
                  Место установки
                  <select
                    value={place}
                    onChange={(e) => setPlace(e.target.value)}
                  >
                    <option value="">Все места</option>
                    {places.map((p) => (
                      <option key={p.id} value={p.id}>
                        {p.name}
                      </option>
                    ))}
                  </select>
                </label>
              </div>
            )}
            <table>
              <thead>
                <tr>
                  <th>{machinesTab ? "Инв. номер" : "Код"}</th>
                  <th>Наименование</th>
                  <th>{machinesTab ? "Место установки" : "Остаток, шт."}</th>
                </tr>
              </thead>
              <tbody>
                {machinesTab
                  ? machines.map((m) => (
                      <tr
                        key={m.id}
                        className={m.id === selected ? "active" : ""}
                      >
                        <td className="code">{m.inventory_no}</td>
                        <td>
                          <button
                            className="row-btn"
                            onClick={() => {
                              setSelected(m.id);
                              setEditing(null);
                            }}
                          >
                            {m.name}
                          </button>
                        </td>
                        <td>{m.location ?? "—"}</td>
                      </tr>
                    ))
                  : parts.map((p) => (
                      <tr key={p.id}>
                        <td className="code">{p.code}</td>
                        <td>
                          {editable ? (
                            <button
                              className="row-btn"
                              onClick={() =>
                                setEditing({ kind: "part", item: p })
                              }
                            >
                              {p.name}
                            </button>
                          ) : (
                            p.name
                          )}
                        </td>
                        <td>{p.stock}</td>
                      </tr>
                    ))}
              </tbody>
            </table>
            {!(machinesTab ? machines : parts).length && (
              <p className="empty">
                {loaded ? "Записей не найдено" : "Загрузка…"}
              </p>
            )}
          </section>
          {editing?.kind === "machine" ? (
            <MachineForm
              key={"m" + (editing.item?.id ?? "new")}
              item={editing.item}
              places={places}
              cancel={() => setEditing(null)}
              done={(id) => {
                setEditing(null);
                setQ("");
                setPlace("");
                setSelected(id);
                refresh();
              }}
            />
          ) : editing?.kind === "part" ? (
            <PartForm
              key={"p" + (editing.item?.id ?? "new")}
              item={editing.item}
              cancel={() => setEditing(null)}
              done={() => {
                setEditing(null);
                refresh();
              }}
            />
          ) : (
            machinesTab &&
            card &&
            selected === card.id && (
              <Details
                key={card.id}
                card={card}
                parts={parts}
                editable={editable}
                refresh={refresh}
                edit={() => setEditing({ kind: "machine", item: card })}
              />
            )
          )}
        </div>
      </main>
    </>
  );
}

function App() {
  const [user, setUser] = useState<User | null>(null);
  const [ready, setReady] = useState(false);
  const [error, setError] = useState("");
  useEffect(() => {
    const end = () => setUser(null);
    window.addEventListener("session-ended", end);
    api<User>("/auth/me")
      .then(setUser)
      .catch((err) => {
        if (!(err instanceof ApiError && err.status === 401))
          setError(message(err));
      })
      .finally(() => setReady(true));
    return () => window.removeEventListener("session-ended", end);
  }, []);
  if (!ready) return <main>Загрузка…</main>;
  if (error)
    return (
      <main role="alert">
        {error}{" "}
        <button onClick={() => window.location.reload()}>Повторить</button>
      </main>
    );
  return user ? (
    <Registry user={user} exit={() => setUser(null)} />
  ) : (
    <Login entered={setUser} />
  );
}
createRoot(document.getElementById("root")!).render(<App />);
