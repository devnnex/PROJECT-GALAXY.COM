// Applies only the calendar repair through an existing authenticated CLI profile.
import { spawn } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { join } from 'node:path';

const tools = process.env.GALAXY_TOOLS || join(process.env.LOCALAPPDATA || '', 'GALAXY-Tools');
const cli = process.env.SUPABASE_CLI || join(tools, 'supabase', 'supabase.exe');
const profile = process.env.GALAXY_SUPABASE_PROFILE || join(tools, 'supabase', 'galaxy-profile.yaml');
const migration = await readFile(new URL('../supabase/migrations/20261206010000_calendar_month_scheduling.sql', import.meta.url), 'utf8');
const child = spawn(cli, ['--profile', profile, '--yes', '--output-format', 'json', 'db', 'query', '--remote=xdsqtuubsptpzwadecha'], {
  windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'],
});
let output = '', failure = '';
child.stdout.on('data', chunk => { output += chunk; });
child.stderr.on('data', chunk => { failure += chunk; });
child.stdin.on('error', () => {});
child.stdin.end(`begin;\n${migration}\ncommit;`);
child.on('error', () => { console.error('No se pudo iniciar el CLI de Supabase.'); process.exitCode = 1; });
child.on('exit', code => {
  if (code !== 0) { console.error(failure || output || 'No se pudo aplicar la migración del calendario.'); process.exitCode = 1; }
  else console.log('Calendar scheduling migration applied atomically. Existing calendar data preserved.');
});
