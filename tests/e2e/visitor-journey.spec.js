import { test, expect } from '@playwright/test';

test('a visitor opens the site and sees which version is deployed', async ({ page }) => {
  const errors = [];
  page.on('pageerror', (error) => errors.push(error.message));

  await page.goto('/');

  await expect(page.getByRole('heading', { name: 'CI/CD Demo' })).toBeVisible();
  const expected = process.env.EXPECTED_VERSION;
  await expect(page.getByTestId('version')).toHaveText(
    expected ? `Deployed version: ${expected}` : /^Deployed version: (?!unknown).+/,
  );
  expect(errors).toEqual([]);
});

test('a visitor who opens a deep link still gets the app', async ({ page }) => {
  await page.goto('/some/client/route');

  await expect(page.getByRole('heading', { name: 'CI/CD Demo' })).toBeVisible();
});
