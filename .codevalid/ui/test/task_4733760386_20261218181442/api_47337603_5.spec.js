import { test, expect, cvData, MOCK_URL } from "../../helpers/codevalid-test.js";

const PIN = "1234";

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
  const data = { rideDateTimeLocal: `${date}T08:00:00`, miles, rideMinutes: 30, gasPricePerGallon, weatherUserOverridden: true };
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

test("api_47337603_5: Recorded gas price is used and not marked estimated", async ({ page }) => {
  // Given: a rider (MPG 20) whose rides all have a recorded gas price: today 20 mi @ $3.00, last year 40 mi @ $4.00
  const now = new Date();
  const today = now.toISOString().slice(0, 10);
  const prevYear = `${now.getUTCFullYear() - 1}-03-10`;
  const name = cvData.unique("advrecorded");
  const userId = await apiSignup(page, name);
  await apiSaveSettings(page, userId, { averageCarMpg: 20 });
  await apiRecordRide(page, userId, today, 20, 3.0);
  await apiRecordRide(page, userId, prevYear, 40, 4.0);
  await logIn(page, name);

  // When: the rider opens /dashboard/advanced
  await page.goto("/dashboard/advanced");

  // Then: fuel cost avoided comes from the recorded prices and no value is marked 'Est.'
  const table = page.getByRole("region", { name: "Savings breakdown by time window" }).getByRole("table");
  await expect(table).toBeVisible();
  await expect(table.getByRole("columnheader").nth(4)).toHaveText("Fuel Cost Avoided");

  const expectedFuel = { "This Week": "$3.00", "This Month": "$3.00", "This Year": "$3.00", "All Time": "$11.00" };
  for (const [label, fuel] of Object.entries(expectedFuel)) {
    const fuelCell = table.getByRole("row").filter({ hasText: label }).getByRole("cell").nth(4);
    await expect(fuelCell).toHaveText(fuel);
    await expect(fuelCell).not.toContainText("Est.");
  }
  await expect(table.getByText("Est.", { exact: true })).toHaveCount(0);

  console.log("CODEVALID_TEST_ASSERTION_OK:api_47337603_5");
});
