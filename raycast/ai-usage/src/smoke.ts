import { resolve } from "node:path";
import { readProvider } from "./providers.ts";
import { mainWindow, providers, refresh } from "./usage.ts";

async function smoke() {
  const snapshot = await refresh({}, (provider) => readProvider(provider, resolve("assets/keychain-read.js")));
  for (const provider of providers) {
    const record = snapshot[provider];
    const window = mainWindow(record?.reading);
    console.log(provider, record?.issue ?? (record?.reading?.unlimited ? "unlimited" : window ? "usage window available" : "no window"));
  }
}

void smoke();
