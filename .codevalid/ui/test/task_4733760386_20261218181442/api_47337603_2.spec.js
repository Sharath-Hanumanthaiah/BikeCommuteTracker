import { test, expect, cvData, MOCK_URL } from "../../helpers/codevalid-test.js";

const PIN = "1234";

async function apiSignup(page, name) {
  const res = await page.request.post(`${MOCK_URL}/api/users/signup`, { data: { name, pin: PIN } });
  expect(res.status()).toBe(201);
  return (await res.json()).userId;
}

async function logIn(page, name) {
  await page.goto("/login");
  await page.getByLabel("Name").fill(name);
  await page.getByLabel("PIN").fill(PIN);
  await page.getByRole("button", { name: "Log in" }).click();
  await expect(page).toHaveURL(/\/dashboard$/);
}

test("api_47337603_2: Open dashboard from top navigation link", async ({ page }) => {
  // Given: a signed-in rider on /dashboard
  const name = cvData.unique("advnav");
  await apiSignup(page, name);
  await logIn(page, name);
  await expect(page).toHaveURL(/\/dashboard$/);

  // When: the rider clicks Advanced Stats in the top navigation
  await page
    .getByRole("navigation", { name: "Main navigation" })
    .getByRole("link", { name: "Advanced Stats" })
    .click();

  // Then: the browser is on /dashboard/advanced and the Advanced Statistics Dashboard is shown
  await expect(page).toHaveURL(/\/dashboard\/advanced$/);
  await expect(page.getByText("Advanced statistics", { exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Deep-dive into your savings.", level: 1 })).toBeVisible();
  await expect(
    page.getByRole("region", { name: "Savings breakdown by time window" }).getByRole("heading", { name: "Savings Breakdown" })
  ).toBeVisible();

  console.log("CODEVALID_TEST_ASSERTION_OK:api_47337603_2");
});
