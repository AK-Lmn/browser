// Stub entry point. Real work starts with the headless fetch CLI (see ROADMAP.md).
export const NAME = "browser";
export function version(): string {
  return "0.0.0";
}
if (import.meta.main) console.log(`${NAME} ${version()}`);
