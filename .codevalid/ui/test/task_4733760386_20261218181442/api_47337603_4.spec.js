import { test, expect, cvData, MOCK_URL } from "../../helpers/codevalid-test.js";

const PIN = "1234";
const MPG = 25;
const RATE = 0.5;

const iso = (d) => d.toISOString().slice(0, 10);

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

const usd = (v) => new Intl.NumberFormat("en-US", { style: "currency", currency: "USD", maximumFractionDigits: 2 }).format(v);
const round2 = (v) => Math.round(v * 100) / 100;

test("api_47337603_4: Three savings metrics broken down by four periods", async ({ page }) => {
  // Calendar windows as the dashboard defines them: week from Monday, month from the 1st, year from Jan 1.
  const now = new Date();
  const todayStr = iso(now);
  const dow = (now.getUTCDay() + 6) % 7; // Monday = 0
  const weekStart = iso(new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() - dow)));
  const monthStart = iso(new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1)));
  const yearStart = iso(new Date(Date.UTC(now.getUTCFullYear(), 0, 1)));
  const prevYear = `${now.getUTCFullYear() - 1}-06-15`;

  const rides = [
    { date: todayStr, miles: 10, gas: 3.0 },
    { date: monthStart, miles: 5, gas: 4.0 },
    { date: yearStart, miles: 20, gas: 2.5 },
    { date: prevYear, miles: 50, gas: 3.5 },
  ];
  const inWindow = {
    weekly: (d) => d >= weekStart,
    monthly: (d) => d >= monthStart,
    yearly: (d) => d >= yearStart,
    allTime: () => true,
  };
  const expected = {};
  for (const [w, inside] of Object.entries(inWindow)) {
    const sel = rides.filter((r) => inside(r.date));
    expected[w] = {
      count: sel.length,
      gallons: round2(sel.reduce((a, r) => a + r.miles / MPG, 0)),
      fuel: round2(sel.reduce((a, r) => a + (r.miles / MPG) * r.gas, 0)),
      rate: round2(sel.reduce((a, r) => a + r.miles * RATE, 0)),
    };
  }

  // Given: a rider with MPG and mileage rate set, and rides this week, earlier this month, earlier this year and in a prior year
  const name = cvData.unique("advperiods");
  const userId = await apiSignup(page, name);
  await apiSaveSettings(page, userId, { averageCarMpg: MPG, mileageRateCents: RATE });
  for (const r of rides) await apiRecordRide(page, userId, r.date, r.miles, r.gas);
  await logIn(page, name);

  // When: the rider opens /dashboard/advanced
  await page.goto("/dashboard/advanced");

  // Then: the savings table shows gallons saved, fuel cost avoided and mileage-rate savings per period
  const table = page.getByRole("region", { name: "Savings breakdown by time window" }).getByRole("table");
  await expect(table).toBeVisible();
  const header = table.getByRole("columnheader");
  await expect(header.nth(3)).toHaveText("Gallons Saved");
  await expect(header.nth(4)).toHaveText("Fuel Cost Avoided");
  await expect(header.nth(5)).toHaveText("Mileage Rate");

  const labels = { weekly: "This Week", monthly: "This Month", yearly: "This Year", allTime: "All Time" };
  for (const [w, label] of Object.entries(labels)) {
    const cells = table.getByRole("row").filter({ hasText: label }).getByRole("cell");
    const e = expected[w];
    await expect(cells.nth(0)).toHaveText(label);
    await expect(cells.nth(1)).toHaveText(String(e.count));
    await expect(cells.nth(3)).toHaveText(`${e.gallons.toFixed(2)} gal`);
    await expect(cells.nth(4)).toHaveText(usd(e.fuel));
    await expect(cells.nth(5)).toHaveText(usd(e.rate));
  }

  console.log("CODEVALID_TEST_ASSERTION_OK:api_47337603_4");
});
