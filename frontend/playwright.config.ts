import { defineConfig } from "@playwright/test";

export default defineConfig({
  testDir: "./e2e",
  workers: 1,
  timeout: 40000,
  use: {
    baseURL: process.env.TEST_WEB_URL ?? "http://127.0.0.1:8001",
    channel: process.env.CHROME_CHANNEL || undefined,
  },
});
