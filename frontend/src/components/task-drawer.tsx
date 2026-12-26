"use client";

import { AppIcon } from "@/components/ui/app-icon";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useEffect, useState } from "react";
import { fields, changes, conflicts, fieldNames, mergeDraft, resolveField, readDraft, type Draft, type Fields } from "@/lib/task-draft";
import { api } from "@/lib/api";
import type { ProjectMember, Status, Task, User } from "@/lib/types";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Select } from "@/components/ui/select";
import { MultiSelect } from "@/components/ui/multi-select";
import { resolveColumnColors } from "@/lib/column-colors";
import { formatCreatedAt } from "@/lib/format-created-at";
import {
  formatDueAbsolute,
  formatDueChip,
  formatDueLabel,
  isDueOverdue,
} from "@/lib/format-due-date";
import { DateTimePickerField } from "@/components/ui/datetime-picker";
import {
  URGENCY_OPTIONS,
  urgencyCssVars,
  urgencyFromPriority,
  urgencyLabel,
  urgencyOption,
} from "@/lib/urgency";
import { cn } from "@/lib/utils";
import { UserAvatar } from "@/components/user-avatar";
import { TaskAttachmentsPanel } from "@/components/task-attachments";
import { TaskResult } from "@/components/task-result";
import { TaskActivityPanel } from "@/components/task-activity";

export function TaskDrawer({
  taskId,
  onClose,
  statuses,
  members = [],
  canEdit,
}: {
  taskId: string | null;
  onClose: () => void;
  statuses: Status[];
  members?: ProjectMember[];
  canEdit: boolean;
}) {
  const qc = useQueryClient();
  const { data: meData } = useQuery({
    queryKey: ["me"],
    queryFn: () => api<{ user: User }>("/api/v1/auth/me"),
  });
  const { data } = useQuery({
    queryKey: ["task", taskId],
    enabled: !!taskId,
    queryFn: () => api<{ task: Task }>(`/api/v1/tasks/${taskId}`),
  });
  const key = taskId && meData?.user.id ? `takt.edit.${meData.user.id}.${taskId}` : "";
  const [draft, setDraft] = useState<Draft | null>(null);
  const [storageFailed, setStorageFailed] = useState(false);
  const editing = canEdit && draft?.key === key ? draft : null;

  useEffect(() => {
    setDraft(key ? readDraft(key) : null);
    setStorageFailed(false);
  }, [key]);

  function change(part: Partial<Fields>) {
    if (!editing) return;
    persist({ ...editing, values: { ...editing.values, ...part } });
  }

  function persist(next: Draft) {
    setDraft(next);
    try {
      sessionStorage.setItem(key, JSON.stringify(next));
      setStorageFailed(false);
    } catch { setStorageFailed(true); }
  }

  function discard() {
    try { sessionStorage.removeItem(key); } catch { /* unavailable */ }
    setDraft(null);
    patch.reset();
  }

  function close() {
    if (patch.isPending || (storageFailed && !window.confirm("Закрыть без сохранения правок?"))) return;
    onClose();
  }

  useEffect(() => {
    if (!taskId) return;
    function onKey(e: KeyboardEvent) {
      if (e.key === "Escape") close();
    }
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  });

  const patch = useMutation({
    mutationFn: (d: Draft) => api<{ task: Task }>(`/api/v1/tasks/${taskId}`, {
      method: "PATCH", json: { ...changes(d), expected_updated_at: d.version },
    }),
    onSuccess: (res, submitted) => {
      try { sessionStorage.removeItem(submitted.key); } catch { /* unavailable */ }
      setDraft(current => current === submitted ? null : current);
      qc.setQueryData(["task", res.task.id], res);
      qc.invalidateQueries({ queryKey: ["tasks"] });
      qc.invalidateQueries({ queryKey: ["task-activity", res.task.id] });
    },
    onError: () => { void qc.invalidateQueries({ queryKey: ["task", taskId] }); },
  });

  const remove = useMutation({
    mutationFn: () => api(`/api/v1/tasks/${taskId}`, { method: "DELETE" }),
    onSuccess: () => {
      qc.invalidateQueries({ queryKey: ["tasks"] });
      onClose();
    },
  });

  if (!taskId) return null;
  const task = data?.task;
  const stale = editing && task && editing.version !== task.updated_at;
  const latest = task ? fields(task) : null;
  const disputed = editing && latest ? conflicts(editing, latest) : [];
  function displayValue(field: keyof Fields, value: Fields[keyof Fields]) {
    if (Array.isArray(value)) return value.map(id =>
      members.find(m => m.user_id === id)?.name ?? "Бывший участник").join(", ");
    if (!value) return "Не указано";
    if (field === "priority") return urgencyLabel(value);
    if (field === "status_id") return statuses.find(s => s.id === value)?.name ?? "Удалённый столбец";
    if (field === "due_date") return new Date(value).toLocaleString("ru-RU");
    return value;
  }

  const isAuthor = !!task && !!meData?.user && task.author_id === meData.user.id;
  const status = task ? statuses.find((s) => s.id === task.status_id) : undefined;
  const statusName = status?.name ?? "-";
  const createdLabel = task ? formatCreatedAt(task.created_at) : null;
  const urgency = task ? urgencyOption(task.priority) : null;
  const colColors = status ? resolveColumnColors(status.color) : null;

  return (
    <div className="fixed inset-0 z-50 flex justify-end" role="dialog" aria-modal="true" aria-label="Задача">
      <button type="button" className="absolute inset-0 bg-black/25" aria-label="Закрыть" onClick={close} />
      <aside
        className={cn(
          "relative z-10 flex h-full w-full flex-col border-l border-hairline bg-[var(--surface)] shadow-sm",
          "md:w-[480px] md:max-w-[520px]"
        )}
      >
        <div className="flex items-center justify-between gap-2 border-b border-hairline px-4 py-3">
          <h2 className="text-base font-semibold">{editing ? "Редактирование" : "Задача"}</h2>
          <div className="flex items-center gap-1">
            {canEdit && task && !editing && (
              <Button type="button" variant="secondary" size="sm" disabled={!key} onClick={() => {
                patch.reset();
                const base = fields(task);
                setDraft({ key, version: task.updated_at, base, values: base });
              }}>
                <AppIcon name="edit" size={16} /> Редактировать
              </Button>
            )}
            {editing && (
              <Button type="button" variant="ghost" size="sm" disabled={patch.isPending || !editing.values.title.trim() || !!stale}
                onClick={() => Object.keys(changes(editing)).length ? patch.mutate(editing) : discard()}>
                Сохранить
              </Button>
            )}
            <Button variant="ghost" size="icon" aria-label="Закрыть" onClick={close}>
              <AppIcon name="close" size={20} />
            </Button>
          </div>
        </div>

        <div className="flex-1 space-y-4 overflow-y-auto p-4">
          {task ? (
            editing ? (
              <>
                <fieldset disabled={patch.isPending} className="min-w-0 space-y-4">
                {stale && latest && <div role="alert" className="space-y-3 break-words rounded-lg border border-hairline p-3 text-sm">
                  <p>{disputed.length ? "Задача изменилась. Выберите значение каждого спорного поля." :
                    "Задача изменилась. Остальные правки можно объединить без потерь."}</p>
                  {disputed.map(field => <div key={field} className="space-y-2">
                    <strong>{fieldNames[field]}</strong>
                    {[false, true].map(mine => (
                      <button type="button" key={String(mine)}
                        className="block w-full rounded-md border border-hairline p-2 text-left hover:bg-black/5"
                        onClick={() => persist(resolveField(editing, latest, field, mine))}>
                        <span className="block text-xs text-muted">{mine ? "Моя версия" : "На сервере"}</span>
                        <span className="whitespace-pre-wrap [overflow-wrap:anywhere]">{displayValue(field, (mine ? editing.values : latest)[field])}</span>
                      </button>
                    ))}
                  </div>)}
                  {!disputed.length && <Button type="button" variant="secondary" onClick={() => {
                    persist(mergeDraft(editing, latest, task.updated_at));
                    patch.reset();
                  }}>Объединить изменения</Button>}
                </div>}
                {patch.isError && !stale && <p role="alert">{patch.error.message}</p>}
                {storageFailed && <p role="alert">Браузер не смог сохранить черновик.</p>}
                <Button type="button" variant="ghost" size="sm" onClick={discard}>Отменить правки</Button>
                <div>
                  <label className="label-text" htmlFor="drawer-title">
                    Название
                  </label>
                  <Input id="drawer-title" value={editing.values.title} onChange={(e) => change({ title: e.target.value })} autoFocus />
                </div>
                <div>
                  <label className="label-text" htmlFor="drawer-desc">
                    Описание
                  </label>
                  <textarea
                    id="drawer-desc"
                    className="field min-h-[7rem] resize-y py-2"
                    value={editing.values.description}
                    onChange={(e) => change({ description: e.target.value })}
                    placeholder="Необязательно"
                  />
                </div>
                <div>
                  <label className="label-text" htmlFor="drawer-assignees">
                    Исполнители
                  </label>
                  <MultiSelect
                    id="drawer-assignees"
                    aria-label="Исполнители"
                    values={editing.values.assignee_ids}
                    onChange={(ids) => {
                      if (ids.length === 0) return;
                      change({ assignee_ids: ids });
                    }}
                    options={members.map((m) => ({
                      value: m.user_id,
                      label: m.name,
                      avatarUrl: m.avatar_url,
                    }))}
                    placeholder="Выберите исполнителей"
                    minCount={1}
                  />
                </div>
                <div>
                  <label className="label-text" htmlFor="drawer-status">
                    Статус
                  </label>
                  <Select
                    id="drawer-status"
                    aria-label="Статус"
                    value={editing.values.status_id}
                    onValueChange={(status_id) => change({ status_id })}
                    options={statuses.map((s) => ({ value: s.id, label: s.name }))}
                  />
                </div>
                <div>
                  <label className="label-text" htmlFor="drawer-urgency">
                    Срочность
                  </label>
                  <Select
                    id="drawer-urgency"
                    aria-label="Срочность"
                    value={urgencyFromPriority(editing.values.priority)}
                    onValueChange={(priority) => change({ priority })}
                    options={URGENCY_OPTIONS.map((o) => ({ value: o.value, label: o.label }))}
                  />
                </div>
                <div>
                  <label className="label-text" htmlFor="drawer-due">
                    Срок
                  </label>
                  <DateTimePickerField
                    id="drawer-due"
                    valueIso={editing.values.due_date}
                    onChange={(due_date) => change({ due_date })}
                  />
                </div>
                </fieldset>
                <TaskAttachmentsPanel
                  taskId={task.id}
                  attachments={task.attachments ?? []}
                  editable
                  onChanged={() => {
                    qc.invalidateQueries({ queryKey: ["task", taskId] });
                    qc.invalidateQueries({ queryKey: ["tasks"] });
                    qc.invalidateQueries({ queryKey: ["task-activity", taskId] });
                  }}
                />
                <TaskActivityPanel taskId={task.id} />
                {patch.isPending && <p className="text-xs text-muted">Сохранение…</p>}
                {isAuthor && (
                  <div className="border-t border-hairline pt-4">
                    <Button
                      type="button"
                      variant="ghost"
                      className="text-[var(--danger)] hover:bg-[var(--danger-soft)] hover:text-[var(--danger)]"
                      disabled={remove.isPending}
                      onClick={() => {
                        if (confirm("Удалить задачу?")) remove.mutate();
                      }}
                    >
                      <AppIcon name="delete" size={16} /> Удалить задачу
                    </Button>
                    {remove.isError && (
                      <p className="mt-1 text-sm text-[var(--danger)]">{(remove.error as Error).message}</p>
                    )}
                  </div>
                )}
              </>
            ) : (
              <>
                <div
                  className="overflow-hidden rounded-[var(--radius)] border bg-[var(--urgency-bg)] dark:bg-[var(--urgency-bg-dark)]"
                  style={{
                    ...urgencyCssVars(task.priority),
                    borderColor: colColors?.border ?? "var(--border)",
                    borderLeftWidth: 3,
                    borderLeftColor: urgency?.color ?? colColors?.value,
                  }}
                >
                  <div
                    className="h-1 w-full"
                    style={{ backgroundColor: colColors?.value ?? urgency?.color }}
                    aria-hidden
                  />
                  <div className="space-y-2 px-3 py-2.5">
                    {task.blocked_at && !task.closed_at && (
                      <div className="flex items-start gap-2 rounded-[var(--radius)] bg-[var(--warning-soft)] px-2.5 py-2 text-sm text-foreground">
                        <AppIcon name="alert" size={16} className="mt-0.5 shrink-0 text-[var(--warning)]" />
                        <span className="min-w-0">
                          <span className="font-semibold text-[var(--warning)]">Застряла</span>
                          {task.blocked_reason ? <> — {task.blocked_reason}</> : null}
                          {task.blocked_by?.name && (
                            <span className="block text-xs text-muted">
                              Отметил(а) {task.blocked_by.name} в чек-ине
                            </span>
                          )}
                        </span>
                      </div>
                    )}
                    <p className="text-sm leading-snug text-foreground">
                      <span className="text-muted">Срочность:</span>{" "}
                      <span
                        className="font-semibold text-[var(--urgency-fg)] dark:text-[var(--urgency-fg-dark)]"
                      >
                        {urgencyLabel(task.priority)}
                      </span>
                      <span className="mx-1.5 font-bold text-foreground" aria-hidden>
                        ·
                      </span>
                      <span className="text-muted">Статус:</span> {statusName}
                    </p>
                    {formatDueLabel(task.due_date, new Date(), {
                      isDone: Boolean(task.closed_at),
                    }) && (
                      <p className="text-sm leading-snug text-foreground">
                        <span className="text-muted">
                          {task.closed_at
                            ? "Срок:"
                            : isDueOverdue(task.due_date)
                              ? "Просрочено:"
                              : "До сдачи:"}
                        </span>{" "}
                        <span
                          className={cn(
                            "font-medium",
                            !task.closed_at && isDueOverdue(task.due_date)
                              ? "text-[var(--danger)]"
                              : undefined
                          )}
                        >
                          {formatDueChip(task.due_date, new Date(), {
                            isDone: Boolean(task.closed_at),
                          })}
                          {!task.closed_at && formatDueAbsolute(task.due_date)
                            ? ` · ${formatDueAbsolute(task.due_date)}`
                            : null}
                        </span>
                      </p>
                    )}
                    <div className="flex min-w-0 items-center gap-2">
                      {task.author?.name ? (
                        <>
                          <UserAvatar
                            name={task.author.name}
                            avatarUrl={task.author.avatar_url}
                            size={6}
                          />
                          <span className="min-w-0 truncate text-sm font-medium text-foreground">
                            {task.author.name}
                          </span>
                        </>
                      ) : (
                        <span className="text-sm text-muted">Без автора</span>
                      )}
                      {createdLabel && (
                        <>
                          <span className="text-muted" aria-hidden>
                            ·
                          </span>
                          <span className="shrink-0 text-sm text-muted">{createdLabel}</span>
                        </>
                      )}
                    </div>
                  </div>
                </div>
                <div>
                  <p className="label-text">Название</p>
                  <p className="text-[15px] font-semibold leading-snug text-foreground">{task.title}</p>
                </div>
                <div>
                  <p className="label-text">Описание</p>
                  {task.description?.trim() ? (
                    <p className="whitespace-pre-wrap text-sm leading-relaxed text-foreground">{task.description}</p>
                  ) : (
                    <p className="text-sm text-muted">Без описания</p>
                  )}
                </div>
                <div>
                  <p className="label-text">Исполнители</p>
                  {task.assignees.length ? (
                    <ul className="mt-1 space-y-1.5">
                      {task.assignees.map((a) => (
                        <li key={a.id} className="flex items-center gap-2 text-sm">
                          <UserAvatar name={a.name} avatarUrl={a.avatar_url} size={6} />
                          <span>{a.name}</span>
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p className="text-sm text-muted">Не назначены</p>
                  )}
                </div>
                <TaskResult key={key} task={task} userId={meData?.user.id} canEdit={canEdit} />
                <TaskAttachmentsPanel
                  taskId={task.id}
                  attachments={task.attachments ?? []}
                  editable={false}
                />
                <TaskActivityPanel taskId={task.id} />
              </>
            )
          ) : (
            <p className="text-sm text-muted">Загрузка…</p>
          )}
        </div>
      </aside>
    </div>
  );
}
