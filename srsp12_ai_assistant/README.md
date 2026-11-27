# СРСП 12 — «Мой AI-помощник»

Собственный аналог ChatGPT: Flutter-приложение + отдельный backend, который
обращается к AI. Ответы даёт настоящая модель **Google Gemini**. Ключ хранится
только на сервере, в приложении его нет.

Провайдер переключается одной строкой в `backend/.env`: `AI_PROVIDER=gemini`
(по умолчанию) или `AI_PROVIDER=openai`. Код для OpenAI тоже есть, его не убирали.

Выполнил: Ибраимов Расул, группа Digital marketing 23.314.

```
srsp12_ai_assistant/
├── backend/          Node.js + Express + Gemini SDK (@google/genai) + Firestore
└── my_ai_assistant/  Flutter: flutter_bloc (Cubit), Dio, SSE
```

```
Flutter ──HTTP/SSE──► Express /api/chat ──► Google Gemini API
                         │
                         └──► Cloud Firestore (история диалогов)
```

Доп. функции для «отлично»: **выбор роли AI**, **streaming**, **анализ изображений**.

## Запуск

### 1. Ключи

1. **Gemini**: https://aistudio.google.com/apikey → *Create API key*.
   Впишите ключ в `GEMINI_API_KEY` в `backend/.env`. Модель — `gemini-3.5-flash`
   (`GEMINI_MODEL`), запасная при перегрузке — `gemini-flash-lite-latest`.
   Бесплатного лимита хватает для проверки. При старте сервер сам проверяет,
   что ключ рабочий и модель доступна.
2. **Firebase (Firestore)**: консоль Firebase → проект (например `srsp5-46432`) →
   ⚙ *Настройки проекта* → *Сервисные аккаунты* → *Создать закрытый ключ*.
   Скачанный JSON положите в `backend/service-account.json`.
   Firestore в проекте должен быть включён.

### 2. Backend

```
cd backend
npm install
copy .env.example .env      # и впишите GEMINI_API_KEY
npm start                   # http://localhost:3000
npm test                    # 41 автотест (без сети и ключей)
```

`.env` и `service-account.json` в `.gitignore`: в репозиторий ключи не попадают.
Если ключа нет или Firestore недоступен, сервер не запускается и пишет понятную
причину в журнал.

### 3. Приложение

```
cd my_ai_assistant
flutter pub get
flutter run                                          # эмулятор: сервер = 10.0.2.2:3000
flutter run --dart-define=API_BASE_URL=http://192.168.1.10:3000   # телефон в той же Wi-Fi
flutter test                                         # 24 теста
```

## Backend

| Метод | Путь | Что делает |
|---|---|---|
| POST | `/api/chat` | вопрос → ответ AI одним JSON |
| POST | `/api/chat/stream` | то же, но ответ по частям (Server-Sent Events) |
| GET | `/api/conversations` | список диалогов устройства (новые сверху) |
| GET | `/api/conversations/:id` | диалог с сообщениями |
| DELETE | `/api/conversations/:id` | удалить диалог |
| GET | `/api/roles` | роли AI |
| GET | `/api/health` | проверка сервера |

```jsonc
// POST /api/chat   (заголовок X-Client-Id: <id устройства>)
{ "message": "Что такое Flutter?", "conversationId": "conv_001",
  "role": "teacher",                                         // необязательно
  "image": { "mimeType": "image/jpeg", "data": "<base64>" } } // необязательно
// ответ
{ "success": true, "reply": "Flutter — это...", "conversationId": "conv_001",
  "role": "teacher", "title": "Что такое Flutter?", "userMessage": {…}, "message": {…} }
```

Streaming: события `meta` (conversationId) → `delta` (кусок текста) … → `done`
(тот же JSON, что у `/api/chat`) или `error`. Каждые 15 с сервер шлёт `: ping`,
чтобы соединение не закрылось, пока модель думает.

### Что делает сервер (`backend/src`)

| Требование | Где |
|---|---|
| Проверка входящих данных (zod): текст 1–4000, формат `conv_…`, роль из списка, картинка base64 ≤ 6 МБ, корректный JSON | `validation.js` |
| Запрос в Gemini (API v1beta), ключ из `.env`: system → `systemInstruction`, история → `contents` (`user`/`model`), фото → `inlineData`. При 503 или если модель молчит 25 с — один повтор на запасной модели | `services/geminiService.js` |
| Запасной провайдер OpenAI (`AI_PROVIDER=openai`) с тем же интерфейсом | `services/openaiService.js` |
| System Prompt: общая часть + инструкция роли | `roles.js` |
| Контекст: последние `CONTEXT_MESSAGES` (20) сообщений диалога идут в AI | `services/chatService.js` |
| История в Firestore: `ai_conversations/{id}` + подколлекция `messages` | `storage/firestoreStore.js` |
| Журнал: JSON-строка на каждый запрос (метод, путь, статус, время, клиент, диалог) и на каждый вызов AI (модель, токены, длительность). Тексты сообщений и ключ в журнал не пишутся | `logger.js`, `middleware/common.js` → `logs/requests.log` |
| Rate limit: `RATE_LIMIT_PER_MINUTE` (20) запросов к AI в минуту на устройство → 429 + `Retry-After` | `middleware/common.js` |
| Единый формат ошибок `{ success: false, error: { code, message } }` | `errors.js` |

Вопрос и ответ сохраняются одной операцией и только после успешного ответа AI.
Поэтому после ошибки в истории не остаётся «вопроса без ответа», а «Повторить»
не создаёт дублей.

Диалоги привязаны к анонимному id устройства (`X-Client-Id`): чужие диалоги
нельзя ни увидеть, ни удалить, ни дописать (404).

### Ошибки AI → ответ приложению

| Ситуация | HTTP | code |
|---|---|---|
| Неверные данные | 400 | `VALIDATION_ERROR`, `INVALID_JSON` |
| Слишком частые запросы (наш лимит) | 429 | `RATE_LIMITED` |
| Gemini не ответил за `AI_TIMEOUT_MS` | 504 | `AI_TIMEOUT` |
| Gemini недоступен / перегружен (5xx, сбой сети) | 502 | `AI_UNAVAILABLE` |
| Неверный ключ (Gemini отвечает 400 «API key not valid») | 502 | `AI_AUTH_ERROR` |
| Исчерпан лимит Gemini (429 RESOURCE_EXHAUSTED) | 503 | `AI_RATE_LIMIT` |
| Сработал фильтр безопасности Gemini | 400 | `AI_BLOCKED` |
| Gemini не принял запрос (например, картинку) | 400 | `AI_BAD_REQUEST` |
| Ошибка Firestore | 500 | `DB_ERROR` |

## Приложение (`my_ai_assistant/lib`)

```
core/          config (адрес сервера), AppError, SSE-парсер, Connectivity, id устройства
data/          модели, ChatApi (Dio): обычный ответ, streaming, история
presentation/
  chat/        ChatCubit + ChatState
  history/     HistoryCubit
  screens/     WelcomeScreen, ChatScreen, HistoryScreen
  widgets/     MessageBubble (Markdown), TypingIndicator, ChatInput, состояния
```

**Экраны**
- **Welcome**: логотип, название, описание, кнопки «Начать общение» и «История диалогов».
- **Chat**: сообщения пользователя и AI со временем, Markdown в ответах (код,
  списки), поле ввода и кнопка отправки, «AI печатает…», прокрутка истории.
  Долгое нажатие копирует текст. Роль выбирается по нажатию на заголовок, в меню
  есть «Новый чат» и переключатель «Потоковый ответ».
- **Chat History**: диалоги с датой создания, ролью и числом сообщений. Можно
  открыть, удалить (кнопкой или свайпом с подтверждением), есть «Новый чат» и
  pull-to-refresh.

**Состояния**

| Состояние | Как выглядит |
|---|---|
| Loading | загрузка диалога / истории; во время ответа — «AI печатает…» и прогресс на кнопке |
| Success | сообщения / список диалогов |
| Error | понятный текст + «Повторить» (полоса над полем ввода или экран ошибки) |
| Empty | новый чат: «Чем могу помочь?» + подсказки; история: «Диалогов пока нет» |
| Offline | красная полоса «Нет подключения к интернету», запрос не отправляется |
| Timeout | «Превышено время ожидания» + «Повторить» |

**Поведение при отправке**
- Пока запрос обрабатывается, поле и кнопка заблокированы, второй запрос не уходит.
- После успешной отправки поле ввода очищается (и снимается прикреплённое фото).
- При ошибке текст остаётся в поле, а сообщение помечается «Не отправлено ·
  Повторить». Повтор заменяет неудачную попытку, без дублей.
- Offline: состояние сети берётся из `connectivity_plus`. Если интернет есть, но
  сервер не отвечает, показывается «Не удаётся подключиться к серверу».

## Доп. функции

1. **Выбор роли AI**: универсальный помощник, преподаватель, программист,
   переводчик, консультант. Приложение передаёт `role`, сервер подставляет
   свой System Prompt. Тексты промптов клиенту не отдаются.
2. **Streaming**: `POST /api/chat/stream` (SSE). Приложение читает поток через
   Dio (`ResponseType.stream`) и дописывает текст в пузырь по мере генерации.
   Если поток оборвался, частичный ответ убирается, и сообщение можно повторить.
3. **Анализ изображений**: фото из галереи или камеры (`image_picker`) сжимается
   до 1280 px и уходит в Gemini как `inlineData` (base64). Пример: прикрепить
   скриншот кода и спросить «где ошибка?». Сама картинка в Firestore не
   хранится (лимит документа 1 МБ), в истории остаётся отметка «Изображение».

## Тесты

- `backend/test/app.test.js` (24): формат ответа по заданию, контекст и System Prompt,
  картинка, валидация (5 случаев + битый JSON + нет X-Client-Id), ошибки AI без
  утечки деталей, отсутствие дублей после ошибки, rate limit, streaming
  (успех и ошибка), история, изоляция устройств, роли.
- `backend/test/gemini.test.js` (17): перевод сообщений в формат Gemini (system,
  роли, картинка), потоковый ответ, таймаут, отмена клиентом, фильтр безопасности,
  разбор ошибок Gemini API, проверка ключа при старте.
- `my_ai_assistant/test` (24): SSE-парсер (UTF-8 на границе чанков, ping),
  AppError, `ChatApi` на HTTP-адаптере (stream, 429, `error` в потоке, обрыв),
  `ChatCubit` (успех с streaming и без, «AI печатает…», блокировка повторной
  отправки, ошибка → «Повторить» без дублей, Timeout, Offline, фото и роль,
  открытие из истории), виджеты (Welcome → чат → ответ; ошибка → текст не
  потерян → «Повторить»; история: Empty → список с датой → удаление).

В автотестах Gemini и Firestore заменены заглушками, чтобы тесты шли без сети и
ключей. В рабочем режиме сервер использует только настоящий Gemini и Firestore.
