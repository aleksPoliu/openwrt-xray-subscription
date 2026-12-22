// Minimal test-only adapter for the fixed object selectors used by the updater.
import fs from 'node:fs';
const args = process.argv.slice(2);
const file = args[args.indexOf('-i') + 1];
const selector = args[args.indexOf('-e') + 1];
let value = JSON.parse(fs.readFileSync(file, 'utf8'));
for (const part of selector.replace(/^@\.?/, '').split('.').filter(Boolean)) value = value?.[part];
if (value !== undefined) process.stdout.write(String(value) + '\n');
