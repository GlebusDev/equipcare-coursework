import { test, expect } from "@playwright/test";

test("Остаток обновляется в карточке второго окна, ввод сохраняется", async ({
  browser,
  baseURL,
}) => {
  const context = await browser.newContext({ baseURL });
  const a = await context.newPage();
  await a.goto("/");
  await a.getByLabel("Логин").fill("demo.assets");
  await a.getByLabel("Пароль").fill(process.env.DEMO_EDITOR_PASSWORD!);
  await a.getByRole("button", { name: "Войти" }).click();
  await expect(
    a.getByRole("heading", { name: "Реестр оборудования" }),
  ).toBeVisible();
  const id = Date.now().toString();
  const equipment = "Насос " + id;
  const part = "Уплотнение " + id;
  await a.getByRole("button", { name: "Добавить оборудование" }).click();
  const form = a.locator("form");
  await form.getByLabel("Инвентарный номер").fill("Н-" + id);
  await form.getByLabel("Наименование").fill(equipment);
  await form.getByLabel("Место установки").selectOption("new");
  await form.getByLabel("Название места").fill("Цех " + id);
  await form.getByRole("button", { name: "Сохранить" }).click();
  await expect(a.getByRole("heading", { name: equipment })).toBeVisible();
  await a.getByRole("button", { name: "Комплектующие", exact: true }).click();
  await a.getByRole("button", { name: "Добавить комплектующую" }).click();
  await form.getByLabel("Код").fill("У-" + id);
  await form.getByLabel("Наименование").fill(part);
  await form.getByLabel("Остаток, шт.").fill("4");
  await form.getByRole("button", { name: "Сохранить" }).click();
  await expect(
    a.getByRole("button", { name: part, exact: true }),
  ).toBeVisible();
  const b = await context.newPage();
  await b.goto("/");
  await b.getByRole("button", { name: equipment, exact: true }).click();
  await b
    .getByLabel("Комплектующая", { exact: true })
    .selectOption({ label: "У-" + id + " · " + part });
  await b.getByRole("button", { name: "Привязать", exact: true }).click();
  await expect(b.locator(".linked")).toContainText("4 шт.");
  const editStock = async (quantity: string) => {
    await a.getByRole("button", { name: part, exact: true }).click();
    await form.getByLabel("Остаток, шт.").fill(quantity);
    await form.getByRole("button", { name: "Сохранить" }).click();
    await expect(form).toHaveCount(0);
  };
  await editStock("7");
  await expect(b.locator(".linked")).toContainText("7 шт.");
  await b.getByRole("button", { name: "Редактировать карточку" }).click();
  await b.getByLabel("Модель", { exact: true }).fill("Несохранённая модель");
  await editStock("9");
  await expect(b.getByLabel("Модель", { exact: true })).toHaveValue(
    "Несохранённая модель",
  );
  await b.getByRole("button", { name: "Отмена" }).click();
  await expect(b.locator(".linked")).toContainText("9 шт.");
  await context.close();
});
