import { expect, test } from "bun:test";
import { NAME, version } from "./index";
test("stub", () => {
  expect(NAME).toBe("browser");
  expect(version()).toBe("0.0.0");
});
