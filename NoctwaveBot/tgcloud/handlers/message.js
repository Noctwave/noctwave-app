import { api } from 'sdk';
import { reply } from '../lib/reply.js';

export default async function (message) {
  const text = reply(message);
  if (text) await api.sendMessage({ chat_id: message.chat.id, text });
}
