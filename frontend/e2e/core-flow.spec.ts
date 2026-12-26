import { expect, test, type Page } from "@playwright/test";
import { midPosition } from "../src/lib/board-position";
import { cleanupTaskIds, ensureE2EProject, loginUi } from "./helpers";

test.describe("simple kanban flow", () => {
  test("login → E2E project → create task → overlay → persist", async ({ page }) => {
    const createdIds: string[] = [];

    await loginUi(page);
    const request = page.request;
    const { projectId, headers } = await ensureE2EProject(request);
    await page.goto(`/app/projects/${projectId}`);
    await expect(page).toHaveURL(new RegExp(`projects/${projectId}`), { timeout: 15_000 });

    const title = `E2E задача ${Date.now()}`;
    await page.getByRole("button", { name: /^добавить$/i }).first().click();
    await page.getByLabel(/^название$/i).fill(title);
    await page.getByLabel("Исполнители").click();
    await page.getByRole("option").first().click();
    await page.getByRole("button", { name: /^создать$/i }).click();
    await expect(page.getByRole("heading", { name: title })).toBeVisible({ timeout: 10_000 });

    await page.getByRole("heading", { name: title }).click();
    await expect(page).toHaveURL(/[?&]task=/);
    await expect(page.getByRole("dialog", { name: /задача/i })).toBeVisible();

    await page.getByRole("button", { name: /редактировать/i }).click();
    await page.getByLabel(/^описание$/i).fill("Краткое описание");
    const saved = page.waitForResponse(r => r.request().method() === "PATCH" &&
      r.url().includes("/api/v1/tasks/"));
    await page.getByRole("button", { name: "Сохранить", exact: true }).click();
    const response = await saved;
    expect(response.ok()).toBeTruthy();
    expect((await response.json()).task.description).toBe("Краткое описание");

    await page.goto(`/app/projects/${projectId}`);
    await expect(page).not.toHaveURL(/[?&]task=/);
    await expect(page.getByRole("heading", { name: title })).toBeVisible({ timeout: 10_000 });

    await page.reload();
    await expect(page.getByRole("heading", { name: title })).toBeVisible({ timeout: 10_000 });

    const tasks = await request.get(`/api/v1/tasks?project_id=${projectId}&page_size=100`);
    expect(tasks.ok()).toBeTruthy();
    const items = (await tasks.json()).items as { id: string; title: string }[];
    for (const t of items.filter((x) => x.title === title)) createdIds.push(t.id);
    await cleanupTaskIds(request, headers, createdIds);
  });

  test("mobile board: one column + change column via select", async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await loginUi(page);
    const request = page.request;
    const { projectId, headers } = await ensureE2EProject(request);
    await page.goto(`/app/projects/${projectId}`);
    await expect(page.getByRole("tablist", { name: /режим доски/i })).toBeVisible({ timeout: 15_000 });

    const title = `Mobile ${Date.now()}`;
    await page.getByRole("button", { name: /^добавить$/i }).first().click();
    await page.getByLabel(/^название$/i).fill(title);
    await page.getByLabel("Исполнители").click();
    await page.getByRole("option").first().click();
    await page.getByRole("button", { name: /^создать$/i }).click();
    await expect(page.getByRole("heading", { name: title })).toBeVisible({ timeout: 10_000 });

    const tasks = await request.get(`/api/v1/tasks?project_id=${projectId}&page_size=100`);
    expect(tasks.ok()).toBeTruthy();
    const items = (await tasks.json()).items as { id: string; title: string; status_id: string }[];
    const task = items.find((item) => item.title === title);
    expect(task).toBeTruthy();

    const columnSelect = page.getByRole("combobox", { name: `Столбец «${title}»` });
    const currentLabel = (await columnSelect.textContent())?.trim();
    await columnSelect.click();
    const options = page.getByRole("option");
    expect(await options.count()).toBeGreaterThan(1);
    expect(currentLabel).toBeTruthy();
    await options.nth(1).click();

    await expect
      .poll(async () => {
        const refreshed = await request.get(`/api/v1/tasks?project_id=${projectId}&page_size=100`);
        const list = (await refreshed.json()).items as { id: string; title: string; status_id: string }[];
        return list.find((item) => item.id === task!.id)?.status_id;
      })
      .not.toBe(task!.status_id);
    await cleanupTaskIds(
      request,
      headers,
      [task!.id]
    );
  });

  test("register page is available", async ({ page }) => {
    await page.goto("/register");
    await expect(page.getByRole("heading", { name: /регистрация/i })).toBeVisible();
    await expect(page.getByLabel(/^имя$/i)).toBeVisible();
  });

  test("API move persists column and assignee in E2E project", async ({ request }) => {
    const { projectId, headers } = await ensureE2EProject(request);

    const statusesRes = await request.get(`/api/v1/settings/statuses?project_id=${projectId}`);
    expect(statusesRes.ok()).toBeTruthy();
    const statuses = (await statusesRes.json()).items as { id: string; is_done: boolean }[];
    const open = statuses.find((s) => !s.is_done)!;
    const done = statuses.find((s) => s.is_done)!;

    const projectRes = await request.get(`/api/v1/projects/${projectId}`);
    expect(projectRes.ok()).toBeTruthy();
    const members = (await projectRes.json()).project.members as { user_id: string }[];
    const assigneeIds = members.slice(0, 2).map((m) => m.user_id);

    const created = await request.post("/api/v1/tasks", {
      headers,
      data: {
        title: `API move ${Date.now()}`,
        status_id: open.id,
        project_id: projectId,
        assignee_ids: assigneeIds,
      },
    });
    expect(created.ok()).toBeTruthy();
    const task = (await created.json()).task as { id: string; assignees: unknown[] };
    expect((task.assignees || []).length).toBeGreaterThanOrEqual(1);

    const moved = await request.post(`/api/v1/tasks/${task.id}/move`, {
      headers,
      data: { status_id: done.id, position: 2048 },
    });
    expect(moved.ok()).toBeTruthy();
    expect((await moved.json()).task.status_id).toBe(done.id);

    // Move to first position in done
    const first = await request.post(`/api/v1/tasks/${task.id}/move`, {
      headers,
      data: { status_id: done.id, position: -512 },
    });
    expect(first.ok()).toBeTruthy();
    expect((await first.json()).task.position).toBe(-512);

    await cleanupTaskIds(request, headers, [task.id]);
  });

  test("DnD first position in done column via API order", async ({ request }) => {
    const { projectId, headers } = await ensureE2EProject(request);
    const statuses = (
      await (await request.get(`/api/v1/settings/statuses?project_id=${projectId}`)).json()
    ).items as { id: string; is_done: boolean }[];
    const open = statuses.find((s) => !s.is_done)!;
    const done = statuses.find((s) => s.is_done)!;
    const project = await request.get(`/api/v1/projects/${projectId}`);
    expect(project.ok()).toBeTruthy();
    const members = (await project.json()).project.members as { user_id: string }[];
    const assigneeIds = members.slice(0, 1).map((member) => member.user_id);
    expect(assigneeIds).toHaveLength(1);

    const createdIds: string[] = [];
    async function add(statusId: string, label: string) {
      const response = await request.post("/api/v1/tasks", {
        headers,
        data: {
          title: `DnD ${label} ${Date.now()}`,
          status_id: statusId,
          project_id: projectId,
          assignee_ids: assigneeIds,
        },
      });
      expect(response.ok()).toBeTruthy();
      const task = (await response.json()).task as { id: string; position: number };
      createdIds.push(task.id);
      return task;
    }
    try {
      await add(done.id, "existing");
      const head = await add(done.id, "current head");
      const moving = await add(open.id, "moving");
      expect(head.position).toBeLessThan(0);
      const moved = await request.post(`/api/v1/tasks/${moving.id}/move`, {
        headers,
        data: { status_id: done.id, position: midPosition(undefined, head.position) },
      });
      expect(moved.ok()).toBeTruthy();
      const response = await request.get(
        `/api/v1/tasks?project_id=${projectId}&status_id=${done.id}&page_size=2`
      );
      expect(response.ok()).toBeTruthy();
      const top = (await response.json()).items as { id: string }[];
      expect(top.map(t => t.id)).toEqual([moving.id, head.id]);
    } finally {
      await cleanupTaskIds(request, headers, createdIds);
    }
  });
});

test("новая задача восстанавливается после перезагрузки и удаляется по отмене", async ({page}) => {
  await loginUi(page);
  const { projectId } = await ensureE2EProject(page.request);
  await page.goto(`/app/projects/${projectId}`);
  const add = page.getByRole("button", {name: /^Добавить$/i}).first();
  const title = page.getByLabel(/^Название$/i);
  await add.click();
  await title.fill("Незаконченная карточка");
  await page.getByLabel(/^Описание$/i).fill("Сохранить после перезагрузки");
  await page.reload();
  await add.click();
  await expect(title).toHaveValue("Незаконченная карточка");
  await expect(page.getByLabel(/^Описание$/i)).toHaveValue("Сохранить после перезагрузки");
  await page.getByRole("button", {name: "Отмена", exact:true}).click();
  await add.click();
  await expect(title).toHaveValue("");
});

test("разрешение конфликта сохраняет правки из обеих форм", async ({page}) => {
  await loginUi(page);
  const api = page.request;
  const { projectId, headers } = await ensureE2EProject(api);
  const columns = (await (await api.get(`/api/v1/settings/statuses?project_id=${projectId}`)).json()).items;
  const members = (await (await api.get(`/api/v1/projects/${projectId}`)).json()).project.members;
  const response = await api.post("/api/v1/tasks", {headers, data: {
    title: "Общий план", project_id: projectId, status_id: columns[0].id, assignee_ids: [members[0].user_id],
  }});
  expect(response.ok()).toBeTruthy();
  const task = (await response.json()).task;
  const path = `/api/v1/tasks/${task.id}`;
  try {
    await page.goto(`/app/projects/${projectId}?task=${task.id}`);
    await page.getByRole("button", {name:/редактировать/i}).click();
    await page.locator("#drawer-title").fill("План команды");
    await page.locator("#drawer-desc").fill("Мои заметки");
    const other = await api.patch(path, {headers, data: {title:"План на неделю", priority:"urgent"}});
    expect(other.ok()).toBeTruthy();
    const save = page.getByRole("button",{name:"Сохранить",exact:true});
    if (await save.isEnabled()) await save.click();
    const choice = page.getByRole("button",{name:/На сервере.*План на неделю/i});
    await expect(choice).toBeVisible();
    await expect(page.locator("fieldset [role=alert]")).toHaveCount(1);
    if (process.env.TAKT_QA_SHOT) await page.screenshot({path:process.env.TAKT_QA_SHOT});
    await choice.click();
    await page.getByRole("button",{name:"Объединить изменения"}).click();
    const saved = page.waitForResponse(r => r.url().endsWith(path) && r.request().method()==="PATCH");
    await save.click();
    expect((await saved).ok()).toBeTruthy();
    const current = (await (await api.get(path)).json()).task;
    expect(current).toMatchObject({title:"План на неделю",description:"Мои заметки",priority:"urgent"});
  } finally {
    await cleanupTaskIds(api,headers,[task.id]);
  }
});

test("черновик результата переживает перезагрузку и конфликт версий", async ({ page }) => {
  await page.setViewportSize({ width: 360, height: 740 });
  await loginUi(page);
  const api = page.request;
  const { projectId, headers } = await ensureE2EProject(api);
  const columns = (await (await api.get(`/api/v1/settings/statuses?project_id=${projectId}`)).json()).items;
  const done = columns.find((s: { is_done: boolean }) => s.is_done);
  const members = (await (await api.get(`/api/v1/projects/${projectId}`)).json()).project.members;
  const response = await api.post("/api/v1/tasks", { headers, data: {
    title: "Приёмка результата", project_id: projectId, status_id: done.id, assignee_ids: [members[0].user_id],
  } });
  expect(response.ok()).toBeTruthy();
  const task = (await response.json()).task;
  const path = `/api/v1/tasks/${task.id}`;
  try {
    await page.goto(`/app/projects/${projectId}?task=${task.id}`);
    const section = page.getByRole("region", { name: "Результат работы" });
    await section.getByRole("button", { name: "Добавить текст" }).click();
    const text = section.getByLabel("Что сделано");
    await text.fill("Мой ответ");
    await page.reload();
    await expect(text).toHaveValue("Мой ответ");
    const other = await api.patch(path, { headers, data: { result_text: "Ответ коллеги" } });
    expect(other.ok()).toBeTruthy();
    const save = section.getByRole("button", { name: "Сохранить текст" });
    if (await save.isEnabled()) await save.click();
    await expect(section.getByRole("alert")).toContainText("Ответ коллеги");
    await expect(text).toHaveValue("Мой ответ");
    await expect(save).toBeDisabled();
    expect(await section.evaluate(el => el.scrollWidth <= el.clientWidth)).toBe(true);
    if (process.env.TAKT_RESULT_SHOT) await page.screenshot({path: process.env.TAKT_RESULT_SHOT});
    await section.getByRole("button", { name: "Оставить мой текст" }).click();
    const sent = page.waitForResponse(r => r.url().endsWith(path) && r.request().method() === "PATCH");
    await save.click();
    const result = await sent;
    expect(result.ok()).toBeTruthy();
    expect((await result.json()).task.result_text).toBe("Мой ответ");
    await expect(section.getByRole("button", { name: "Изменить текст" })).toBeVisible();
    // Model closing the tab before the success handler could discard the sent draft.
    await page.evaluate(({ id, userId, version }) => {
      sessionStorage.setItem(`takt.result.${userId}.${id}`, JSON.stringify({ version, text: "Мой ответ" }));
    }, { id: task.id, userId: task.author_id, version: task.updated_at });
    await page.reload();
    await expect(section.getByRole("button", { name: "Изменить текст" })).toBeVisible();
    await expect(section.getByRole("textbox")).toHaveCount(0);
    await expect(section.getByText("Мой ответ", { exact: true })).toBeVisible();
  } finally {
    await cleanupTaskIds(api, headers, [task.id]);
  }
});

test("наблюдатель читает результат без кнопок изменения задачи", async ({ page }) => {
  await loginUi(page);
  const api = page.request;
  const { projectId, headers } = await ensureE2EProject(api);
  const projectPath = `/api/v1/projects/${projectId}`;
  const { project } = await (await api.get(projectPath)).json();
  const columns = (await (await api.get(`/api/v1/settings/statuses?project_id=${projectId}`)).json()).items;
  const done = columns.find((s: { is_done: boolean }) => s.is_done);
  const create = await api.post("/api/v1/tasks", { headers, data: {
    title: "Только чтение", status_id: done.id, project_id: projectId,
    assignee_ids: [project.members[0].user_id],
  } });
  expect(create.ok()).toBeTruthy();
  const { task } = await create.json();
  try {
    const saved = await api.patch(`/api/v1/tasks/${task.id}`, {headers, data: {result_text: "Проверено"}});
    expect(saved.ok()).toBeTruthy();
    // Only the browser sees the viewer fixture. Keep project membership intact.
    await page.route(`**${projectPath}`, route => route.fulfill({ json: {
      project: { ...project, members: project.members.map((m: object) => ({...m, role: "viewer"})) },
    } }));
    await page.goto(`/app/projects/${projectId}?task=${task.id}`);
    const drawer = page.getByRole("dialog", { name: "Задача", exact: true });
    await expect(drawer.getByText("Проверено", {exact: true})).toBeVisible();
    await expect(drawer.getByRole("button", {name: /Редактировать|Изменить текст|Прикрепить/})).toHaveCount(0);
    await expect(page.getByRole("button", {name: /Добавить столбец/})).toHaveCount(0);
  } finally {
    await cleanupTaskIds(api, headers, [task.id]);
  }
});
