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

test("api_47337603_6: Missing gas price uses fallback and is marked Est.", async ({ page }) => {
  const now = new Date();
  const today = now.toISOString().slice(0, 10);
  const prevYear = `${now.getUTCFullYear() - 1}-03-10`;

  // Given: a rider (MPG 20); the fallback gas-price lookup for today is populated; the rider records
  // an unpriced 40-mile ride today and a priced 20-mile ride last year @ $3.00
  const name = cvData.unique("advfallback");
  const userId = await apiSignup(page, name);
  await apiSaveSettings(page, userId, { averageCarMpg: 20 });
  const lookup = await page.request.get(`${MOCK_URL}/api/rides/gas-price?date=${today}&grade=Regular`, {
    headers: { "X-User-Id": String(userId) },
  });
  expect(lookup.status()).toBe(200);
  const fallback = await lookup.json();
  expect(fallback.isAvailable).toBe(true);
  const fp = Number(fallback.pricePerGallon);

  await apiRecordRide(page, userId, today, 40);
  await apiRecordRide(page, userId, prevYear, 20, 3.0);
  await logIn(page, name);

  // When: the rider opens /dashboard/advanced
  await page.goto("/dashboard/advanced");

  // Then: every period's fuel cost value that includes the unpriced ride uses the fallback price and is marked 'Est.'
  const usd = (v) => new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", maximumFractionDigits: 2 }).format(v);
  const recent = Math.round((40 / 20) * fp * 100) / 100;
  const all = Math.round(((40 / 20) * fp + 3.0) * 100) / 100;
  const expectedFuel = { "This Week": recent, "This Month": recent, "This Year": recent, "All Time": all };

  const table = page.getByRole("region", { name: "Savings breakdown by time window" }).getByRole("table");
  await expect(table).toBeVisible();
  for (const [label, fuel] of Object.entries(expectedFuel)) {
    const fuelCell = table.getByRole("row").filter({ hasText: label }).getByRole("cell").nth(4);
    await expect(fuelCell).toContainText(usd(fuel));
    await expect(fuelCell.getByText("Est.", { exact: true })).toBeVisible();
  }

  console.log("CODEVALID_TEST_ASSERTION_OK:api_47337603_6");
});
