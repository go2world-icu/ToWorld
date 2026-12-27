const brand = 'ToWorld';

final _names = RegExp(
  r'https?://[^\s"]+|FlClash(?:Core(?:\.exe)?|HelperService(?:\.exe)?|\.lock)\b|FlClash',
);

String brandMessage(String message) => message.replaceAllMapped(
  _names,
  (match) => match[0] == 'FlClash' ? brand : match[0]!,
);
