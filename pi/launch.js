const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const model = process.env.AIU_PI_MODEL;
const endpoint = process.env.AIU_PI_ENDPOINT;
if (!model || !endpoint) throw new Error('Не заданы модель или адрес PI');
const dir = path.join(process.env.HOME, '.pi', 'agent');
fs.mkdirSync(dir, { recursive: true });
const file = path.join(dir, 'models.json');
const config = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file, 'utf8')) : {};
config.providers ||= {};
config.providers.aiu_local = {
  baseUrl: endpoint, api: 'openai-completions', apiKey: 'local',
  models: [{ id: model, name: model, reasoning: true, input: ['text'], contextWindow: 32768, maxTokens: 8192 }],
};
fs.writeFileSync(file, JSON.stringify(config, null, 2) + '\n', { mode: 0o600 });
const thinking = model === 'inkling-pi' ? ['--thinking', 'high'] : [];
const result = spawnSync('pi', ['--provider', 'aiu_local', '--model', model, ...thinking, ...process.argv.slice(2)], { stdio: 'inherit' });
if (result.error) throw result.error;
process.exit(result.status ?? 1);
