const NEVER_KEY = "takt_push_prompt_never";

type PushStatus = {
  supported: boolean;
  configured: boolean;
  subscribed: boolean;
};

export function isPushPromptNever(): boolean {
  if (typeof window === "undefined") return true;
  try {
    return localStorage.getItem(NEVER_KEY) === "1";
  } catch {
    return false;
  }
}

export function setPushPromptNever(): void {
  try {
    localStorage.setItem(NEVER_KEY, "1");
  } catch {
    /* ignore */
  }
}

/** Should we show the soft prompt after a page load? */
export function shouldShowPushPrompt(status: PushStatus): boolean {
  if (typeof window === "undefined") return false;
  if (isPushPromptNever()) return false;
  // Ask whenever browser push is not active, including after a grant that has
  // not yet been paired with a Push API subscription.
  return status.supported && status.configured && !status.subscribed;
}
