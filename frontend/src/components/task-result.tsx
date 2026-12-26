"use client";

import { useEffect, useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { TaskAttachmentsPanel } from "@/components/task-attachments";
import { Button } from "@/components/ui/button";
import { api } from "@/lib/api";
import type { Task } from "@/lib/types";

type Draft = { version: string; text: string };

function restore(key: string): Draft | null {
  if (!key) return null;
  try {
    const value = JSON.parse(sessionStorage.getItem(key) ?? "null");
    if (typeof value?.version === "string" && value.version &&
        typeof value.text === "string" && value.text.length <= 10000) return value;
  } catch { /* Private browsing can disable storage. */ }
  return null;
}

export function TaskResult({ task, userId, canEdit }: { task: Task; userId?: string; canEdit: boolean }) {
  const qc = useQueryClient();
  const key = userId ? `takt.result.${userId}.${task.id}` : "";
  const saved = task.result_text ?? "";
  const [draft, setDraft] = useState<Draft | null>(() => {
    const local = restore(key);
    // A successful write can reach the server just before a reload cancels the response.
    if (local && local.version !== task.updated_at && local.text.trim() === saved) return null;
    return local;
  });
  useEffect(() => {
    if (draft || !key) return;
    try { sessionStorage.removeItem(key); } catch { /* Storage disabled. */ }
  }, [draft, key]);
  const [storageFailed, setStorageFailed] = useState(false);
  const stale = draft !== null && draft.version !== task.updated_at;

  function persist(next: Draft | null) {
    setDraft(next);
    if (!key) return;
    try {
      if (next) sessionStorage.setItem(key, JSON.stringify(next));
      else sessionStorage.removeItem(key);
      setStorageFailed(false);
    } catch { setStorageFailed(true); }
  }

  const files = task.result_attachments ?? [];
  const completed = Boolean(task.closed_at || task.status?.is_done);

  function refresh() {
    qc.invalidateQueries({ queryKey: ["task", task.id] });
    qc.invalidateQueries({ queryKey: ["tasks"] });
    qc.invalidateQueries({ queryKey: ["task-activity", task.id] });
  }

  const save = useMutation({
    mutationFn: ({ text, version }: Draft) =>
      api<{ task: Task }>(`/api/v1/tasks/${task.id}`, {
        method: "PATCH",
        json: { result_text: text.trim() || null, expected_updated_at: version },
      }),
    onError: refresh,
    onSuccess: (data) => {
      qc.setQueryData(["task", task.id], data);
      persist(null);
      refresh();
    },
  });

  if ((!completed || !canEdit) && !saved && !files.length && (!canEdit || draft === null)) return null;

  return (
    <section
      aria-label="Результат работы"
      className="space-y-2 rounded-[var(--radius)] border border-hairline p-3"
    >
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="text-sm font-semibold">Результат работы</h3>
        {canEdit && completed && draft === null && (
          <button
            type="button"
            className="text-[13px] font-semibold text-[var(--accent)]"
            disabled={!userId}
            onClick={() => persist({ text: saved, version: task.updated_at })}
          >
            {saved ? "Изменить текст" : "Добавить текст"}
          </button>
        )}
      </div>
      {canEdit && draft !== null ? (
        <>
          <textarea
            autoFocus
            aria-label="Что сделано"
            placeholder="Что удалось сделать?"
            className="field min-h-[6rem] resize-y py-2"
            maxLength={10000}
            value={draft.text}
            disabled={save.isPending}
            onChange={(e) => persist({ ...draft, text: e.target.value })}
          />
          {storageFailed && <p role="status">Черновик доступен до закрытия карточки.</p>}
          {!completed ? (
            <p role="alert">Задачу открыли заново. Черновик можно сохранить после завершения.</p>
          ) : stale ? (
            <div role="alert" className="space-y-2 break-words text-sm">
              <p>Задача изменилась. Сейчас в результате</p>
              <p className="whitespace-pre-wrap">{saved || "Текст отсутствует"}</p>
              <div className="flex flex-wrap gap-2">
                <Button size="sm" disabled={save.isPending} onClick={() => {
                  save.reset();
                  persist({ ...draft, version: task.updated_at });
                }}>Оставить мой текст</Button>
                <Button size="sm" variant="ghost" disabled={save.isPending} onClick={() => {
                  save.reset();
                  persist(null);
                }}>Взять актуальный</Button>
              </div>
            </div>
          ) : null}
          {save.isError && !stale && completed && <p role="alert" className="text-sm text-[var(--danger)]">{save.error.message}</p>}
          <div className="flex flex-wrap gap-2">
            <Button
              size="sm"
              disabled={save.isPending || draft.text.trim() === saved || !completed || stale}
              onClick={() => save.mutate(draft)}
            >
              {save.isPending ? "Сохранение…" : draft.text.trim() ? "Сохранить текст" : "Удалить текст"}
            </Button>
            <Button
              size="sm"
              variant="ghost"
              disabled={save.isPending}
              onClick={() => {
                save.reset();
                persist(null);
              }}
            >
              Отмена
            </Button>
          </div>
        </>
      ) : saved ? (
        <p className="whitespace-pre-wrap break-words text-sm leading-relaxed">{saved}</p>
      ) : !files.length ? (
        <p className="text-xs text-muted">По желанию опишите, что сделано, или прикрепите файлы.</p>
      ) : null}
      <TaskAttachmentsPanel
        taskId={task.id}
        attachments={files}
        editable={canEdit && completed}
        isResult
        onChanged={refresh}
      />
    </section>
  );
}
