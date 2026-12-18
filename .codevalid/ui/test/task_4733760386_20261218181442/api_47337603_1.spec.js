import { test, expect, cvData, MOCK_URL } from "../../helpers/codevalid-test.js";

const PIN = "1234";
const today = () => new Date().toISOString().slice(0, 10);

async function apiSignup(page, name) {
  const res = await page.request.post(`${MOCK_URL}/api/users/signup`, { data: { name, pin: PIN } });
  expect(res.status()).toBe(201);
  return (await res.json()).userId;
}

async function apiSaveSettings(page, userId, settings) {
  const res = await page.request.put(`${MOCK_URL}/api/users/me/settings`, {
    headers: { "X-User-Id": String(userId) },
    data: settings,
  });
  expect(res.status()).toBe(200);
}

async function apiRecordRide(page, userId, date, miles, gasPricePerGallon) {
  const data = { rideDateTimeLocal: `${date}T08:00:00`, miles, rideMinutes: 30, weatherUserOverridden: true };
  if (gasPricePerGallon !== undefined) data.gasPricePerGallon = gasPricePerGallon;
  const res = await page.request.post(`${MOCK_URL}/api/rides`, { headers: { "X-User-Id": String(userId) }, data });
  expect(res.status()).toBe(201);
}

async function logIn(page, name) {
  await page.goto("/login");
  await page.getByLabel("Name").fill(name);
  await page.getByLabel("PIN").fill(PIN);
  await page.getByRole("button", { name: "Log in" }).click();
  await expect(page).toHaveURL(/\/dashboard$/);
}

test("api_47337603_1: Open dashboard by direct address", async ({ page }) => {
  // Given: a signed-in rider with MPG 25, mileage rate 0.5 and one 10-mile ride today at $3.00/gal
  const name = cvData.unique("advdirect");
  const userId = await apiSignup(page, name);
  await apiSaveSettings(page, userId, { averageCarMpg: 25, mileageRateCents: 0.5 });
  await apiRecordRide(page, userId, today(), 10, 3.0);
  await logIn(page, name);

  // When: the rider goes directly to /dashboard/advanced
  await page.goto("/dashboard/advanced");

  // Then: the Advanced Statistics Dashboard loads with this rider's savings statistics
  await expect(page).toHaveURL(/\/dashboard\/advanced$/);
  await expect(page.getByRole("heading", { name: "Deep-dive into your savings.", level: 1 })).toBeVisible();
  const breakdown = page.getByRole("region", { name: "Savings breakdown by time window" });
  await expect(breakdown.getByRole("heading", { name: "Savings Breakdown" })).toBeVisible();
  await expect(page.getByRole("alert")).toHaveCount(0);

  const allTime = breakdown.getByRole("row").filter({ hasText: "All Time" });
  const cells = allTime.getByRole("cell");
  await expect(cells.nth(0)).toHaveText("All Time");
  await expect(cells.nth(1)).toHaveText("1");
  await expect(cells.nth(2)).toHaveText("10.0 mi");
  await expect(cells.nth(3)).toHaveText("0.40 gal");
  await expect(cells.nth(4)).toHaveText("$1.20");
  await expect(cells.nth(5)).toHaveText("$5.00");

  console.log("CODEVALID_TEST_ASSERTION_OK:api_47337603_1");
});
