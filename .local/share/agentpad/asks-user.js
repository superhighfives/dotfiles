// Whether an agent's final reply ends by asking the user something. A turn like that waits for
// the user, like a dialog. Only the last two paragraphs count (a question and the options under
// it), so a question quoted earlier in a report does not. Code is ignored.
export function asksUser(text) {
  const prose = text.replace(/```[\s\S]*?```/g, "").replace(/`[^`\n]*`/g, "");
  const ending = prose.trim().split(/\n\s*\n/).slice(-2).join("\n");
  return /\?(?=[\s*_)"']|$)/.test(ending);
}
