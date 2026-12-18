import { expect, test } from "@playwright/test";
import { loginUi } from "./helpers";

test("магазины доступны только до первого входа в приложение", async ({ page }) => {
  let mobile = false;
  await page.route("**/api/v1/auth/me", async route => {
    const response = await route.fetch();
    const data = await response.json();
    await route.fulfill({ response, json: { ...data, has_mobile_login: mobile } });
  });
  await loginUi(page);
  const promo = page.getByRole("button", { name: "Takt на телефоне" });
  await promo.click();
  const dialog = page.getByRole("dialog", { name: "Takt на телефоне" });
  await expect(dialog.getByRole("link")).toHaveCount(3);
  await expect(dialog.locator("img")).toHaveCount(3);
  await page.keyboard.press("Escape");
  await page.setViewportSize({ width: 320, height: 568 });
  await page.getByRole("button", { name: "Меню", exact: true }).click();
  await promo.click();
  await expect(dialog.getByRole("link", { name: /RuStore/ })).toBeVisible();
  expect(await dialog.evaluate(el => el.scrollWidth <= el.clientWidth)).toBe(true);
  mobile = true;
  await page.reload();
  await page.getByRole("button", { name: "Меню", exact: true }).click();
  await expect(page.getByRole("navigation", { name: "Проекты" })).toBeVisible();
  await expect(promo).toHaveCount(0);
});
