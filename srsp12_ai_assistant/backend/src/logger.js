import fs from 'node:fs';
import path from 'node:path';

/**
 * Журнал в формате JSON Lines: одна строка — одно событие.
 * Пишется в консоль и (если задан) в файл. Тексты сообщений и
 * API-ключ в журнал не попадают — только служебные поля.
 */
export function createLogger({ file, silent = false } = {}) {
  let stream = null;
  if (file) {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    stream = fs.createWriteStream(file, { flags: 'a' });
  }

  function write(level, event, fields = {}) {
    const line = JSON.stringify({ time: new Date().toISOString(), level, event, ...fields });
    if (!silent) (level === 'error' ? console.error : console.log)(line);
    stream?.write(line + '\n');
  }

  return {
    info: (event, fields) => write('info', event, fields),
    warn: (event, fields) => write('warn', event, fields),
    error: (event, fields) => write('error', event, fields),
  };
}
