"use client";

import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { TaskAttachmentsPanel } from "@/components/task-attachments";
import { Button } from "@/components/ui/button";
import { api } from "@/lib/api";
import type { Task } from "@/lib/types";

export function TaskResult({ task }: { task: Task }) {
  const qc = useQueryClient();
  const [draft, setDraft] = useState<string | null>(null);
  const files = task.result_attachments ?? [];
  const saved = task.result_text ?? "";
  const completed = Boolean(task.closed_at || task.status?.is_done);

  function refresh() {
    qc.invalidateQueries({ queryKey: ["task", task.id] });
    qc.invalidateQueries({ queryKey: ["tasks"] });
    qc.invalidateQueries({ queryKey: ["task-activity", task.id] });
  }

  const save = useMutation({
    mutationFn: (text: string) =>
      api<{ task: Task }>(`/api/v1/tasks/${task.id}`, {
        method: "PATCH",
        json: { result_text: text.trim() || null },
      }),
    onSuccess: (data) => {
      qc.setQueryData(["task", task.id], data);
      setDraft(null);
      refresh();
    },
  });

  if (!completed && !saved && !files.length && draft === null) return null;

  return (
    <section
      aria-label="Результат работы"
      className="space-y-2 rounded-[var(--radius)] border border-hairline p-3"
    >
      <div className="flex items-center justify-between gap-2">
        <h3 className="text-sm font-semibold">Результат работы</h3>
        {completed && draft === null && (
          <button
            type="button"
            className="text-[13px] font-semibold text-[var(--accent)]"
            onClick={() => setDraft(saved)}
          >
            {saved ? "Изменить текст" : "Добавить текст"}
          </button>
        )}
      </div>
      {draft !== null ? (
        <>
          <textarea
            autoFocus
            aria-label="Что сделано"
            placeholder="Что удалось сделать?"
            className="field min-h-[6rem] resize-y py-2"
            maxLength={10000}
            value={draft}
            disabled={save.isPending}
            onChange={(e) => setDraft(e.target.value)}
          />
          {save.isError && <p role="alert" className="text-sm text-[var(--danger)]">{save.error.message}</p>}
          <div className="flex gap-2">
            <Button
              size="sm"
              disabled={save.isPending || draft.trim() === saved || !completed}
              onClick={() => save.mutate(draft)}
            >
              {save.isPending ? "Сохранение…" : draft.trim() ? "Сохранить текст" : "Удалить текст"}
            </Button>
            <Button
              size="sm"
              variant="ghost"
              disabled={save.isPending}
              onClick={() => {
                save.reset();
                setDraft(null);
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
        editable={completed}
        isResult
        onChanged={refresh}
      />
    </section>
  );
}
