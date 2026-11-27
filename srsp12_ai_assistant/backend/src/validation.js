import { z } from 'zod';

import { AppError } from './errors.js';
import { ROLE_IDS } from './roles.js';

export const MAX_MESSAGE_LENGTH = 4000;
/** ~4.5 МБ картинки в base64. Приложение сжимает фото до 1280 px. */
export const MAX_IMAGE_BASE64 = 6_000_000;

const conversationId = z
  .string()
  .regex(/^conv_[A-Za-z0-9_-]{1,64}$/, 'conversationId должен иметь вид conv_xxx');

export const chatRequestSchema = z
  .object({
    message: z.string().trim().max(MAX_MESSAGE_LENGTH, `Сообщение длиннее ${MAX_MESSAGE_LENGTH} символов`).default(''),
    conversationId: conversationId.optional(),
    role: z.enum(ROLE_IDS).optional(),
    image: z
      .object({
        mimeType: z.enum(['image/jpeg', 'image/png', 'image/webp', 'image/gif']),
        data: z
          .string()
          .min(16, 'Пустое изображение')
          .max(MAX_IMAGE_BASE64, 'Изображение слишком большое')
          .regex(/^[A-Za-z0-9+/=\s]+$/, 'Изображение должно быть в base64'),
      })
      .optional(),
  })
  .refine((body) => body.message.length > 0 || body.image, {
    message: 'Введите сообщение или прикрепите изображение',
    path: ['message'],
  });

export const conversationIdSchema = conversationId;

/** Проверяет данные и возвращает их или бросает AppError(400). */
export function parse(schema, data) {
  const result = schema.safeParse(data ?? {});
  if (result.success) return result.data;
  const issues = result.error.issues.map((i) => ({ field: i.path.join('.') || '(body)', message: i.message }));
  throw new AppError(400, 'VALIDATION_ERROR', issues[0].message, { details: issues });
}
