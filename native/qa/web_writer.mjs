import { createRequire } from 'node:module';
import fs from 'node:fs/promises';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';

const require = createRequire(path.join(process.cwd(), 'frontend/package.json'));
const { chromium } = require('@playwright/test');

const required = ['TAKT_WEB_PORT', 'TAKT_LOCAL_QA_PORT', 'TAKT_LOCAL_QA_PASSWORD_FILE', 'TAKT_WEB_FOLDER'];
for (const name of required) {
  if (!process.env[name]) throw new Error(`Missing ${name}`);
}
const webPort = Number(process.env.TAKT_WEB_PORT);
const qaPort = Number(process.env.TAKT_LOCAL_QA_PORT);
if (![webPort, qaPort].every((n) => Number.isInteger(n) && n > 0 && n < 65536)) {
  throw new Error('Invalid local port');
}
const folder = path.resolve(process.env.TAKT_WEB_FOLDER);
const password = (await fs.readFile(process.env.TAKT_LOCAL_QA_PASSWORD_FILE, 'utf8')).trim();
if (!password) throw new Error('Password file is empty');
const baseUrl = `http://127.0.0.1:${webPort}`;
const projectFile = path.join(folder, 'project');

async function waitForFile(file, timeoutMs) {
  const end = Date.now() + timeoutMs;
  while (Date.now() < end) {
    try {
      await fs.access(file);
      return;
    } catch {
      await delay(200);
    }
  }
  throw new Error('Timed out waiting for signal');
}

let stage = 'starting';
let browser;
try {
  stage = 'waiting for project';
  await waitForFile(projectFile, 80_000);
  const projectId = (await fs.readFile(projectFile, 'utf8')).trim();
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(projectId)) {
    throw new Error('Invalid project id');
  }

  stage = 'opening isolated browser';
  const channel = process.env.PW_CHANNEL || 'chrome';
  browser = await chromium.launch({ headless: true, channel });
  const context = await browser.newContext({ viewport: { width: 1280, height: 900 } });
  await context.route('**/*', async (route) => {
    try {
      const url = new URL(route.request().url());
      if (url.protocol === 'http:' && url.hostname === '127.0.0.1' && [webPort, qaPort].includes(Number(url.port))) {
        await route.continue();
      } else {
        await route.abort('blockedbyclient');
      }
    } catch {
      await route.abort('blockedbyclient');
    }
  });
  const page = await context.newPage();
  page.setDefaultTimeout(15_000);

  stage = 'signing in';
  await page.goto(`${baseUrl}/login`, { timeout: 35000 });
  await page.waitForLoadState('networkidle', { timeout: 8000 }).catch(() => {});
  await page.locator('#login-email').fill('qa-native@example.com');
  await page.locator('#login-password').fill(password);
  await page.getByRole('button', { name: 'Войти', exact: true }).click();
  await page.waitForURL(/\/app\/projects(?:\/|$)/, { timeout: 15_000 });

  stage = 'preparing task form';
  await page.goto(`${baseUrl}/app/projects/${projectId}`);
  await page.waitForLoadState('networkidle', { timeout: 8000 }).catch(() => {});
  await page.getByRole('button', { name: /^добавить$/i }).first().click();
  await page.getByLabel(/^название$/i).fill('Подготовить отчёт за семестр');
  await page.getByLabel('Исполнители').click();
  await page.getByRole('option').first().click();
  await page.getByLabel(/^название$/i).click();
  const submit = page.getByRole('button', { name: /^создать$/i });
  await submit.click({ trial: true });
  await fs.writeFile(path.join(folder, 'ready'), 'ready\n', { mode: 0o600 });

  stage = 'waiting for submit signal';
  await waitForFile(path.join(folder, 'submit'), 90_000);
  stage = 'creating task';
  const responsePromise = page.waitForResponse((response) =>
    response.url().includes('/api/v1/tasks') && response.request().method() === 'POST'
  );
  await submit.click();
  const response = await responsePromise;
  if (!response.ok()) throw new Error('Task request failed');
  await page.getByText('Подготовить отчёт за семестр', { exact: true }).first().waitFor({ state: 'visible', timeout: 15_000 });
  await page.screenshot({ path: path.join(folder, 'web-created.png'), fullPage: true });
  await fs.writeFile(path.join(folder, 'done'), 'done\n', { mode: 0o600 });
  console.log('done');
} catch {
  await fs.writeFile(path.join(folder, 'failed'), 'failed');
  console.error(`failed: ${stage}`);
  process.exitCode = 1;
} finally {
  await browser?.close().catch(() => {});
}
