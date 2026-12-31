// Only respond to commands in private chats. Never echo user input.
export function reply(message) {
  if (message.chat?.type !== 'private' || !message.text?.startsWith('/')) return;
  const command = message.text.split(/\s/, 1)[0].toLowerCase().replace(/@noctwavebot$/, '');
  switch (command) {
    case '/start':
    case '/help':
      return 'Noctwave · Сообщество ритмов\n\nРаздел пока в разработке. Просмотр и сохранение ритмов будут доступны без регистрации.\n\n/profile — статус профиля\n/privacy — данные и приватность';
    case '/profile':
      return 'Подключение профиля пока недоступно. Личные настройки можно изменить в приложении Noctwave.';
    case '/privacy':
      return 'Бот отвечает на команды без записи переписки в базу Noctwave. Telegram обрабатывает сообщения по своим правилам. Не присылай сюда пароли, коды входа или личные данные.';
  }
}
