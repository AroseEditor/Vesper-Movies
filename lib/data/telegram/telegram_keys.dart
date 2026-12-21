
const telegramApiIdPlaceholder = 0;

const telegramApiHashPlaceholder = '';

const builtInTelegramApiId = int.fromEnvironment('VYSE_TELEGRAM_API_ID', defaultValue: telegramApiIdPlaceholder);
const builtInTelegramApiHash = String.fromEnvironment('VYSE_TELEGRAM_API_HASH', defaultValue: telegramApiHashPlaceholder);

bool get hasBuiltInTelegramKey => builtInTelegramApiId > 0 && builtInTelegramApiHash.length == 32;
