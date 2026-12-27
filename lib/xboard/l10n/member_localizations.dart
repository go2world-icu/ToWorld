import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/l10n/l10n_en.dart';
import 'package:fl_clash/l10n/l10n_es.dart';
import 'package:fl_clash/l10n/l10n_fr.dart';
import 'package:fl_clash/l10n/l10n_ja.dart';
import 'package:fl_clash/l10n/l10n_ko.dart';
import 'package:fl_clash/l10n/l10n_ru.dart';
import 'package:fl_clash/l10n/l10n_zh.dart';
import 'package:flutter/widgets.dart';

import 'brand_message.dart';

AppLocalizations lookupMemberLocalizations(Locale locale) =>
    switch (locale.languageCode) {
      'en' => _MemberEn(),
      'es' => _MemberEs(),
      'fr' => _MemberFr(),
      'ja' => _MemberJa(),
      'ko' => _MemberKo(),
      'ru' => _MemberRu(),
      'zh' => _MemberZh(),
      _ => lookupAppLocalizations(locale),
    };

class _MemberEn extends AppLocalizationsEn with _MemberMessages {}

class _MemberEs extends AppLocalizationsEs with _MemberMessages {}

class _MemberFr extends AppLocalizationsFr with _MemberMessages {}

class _MemberJa extends AppLocalizationsJa with _MemberMessages {}

class _MemberKo extends AppLocalizationsKo with _MemberMessages {}

class _MemberRu extends AppLocalizationsRu with _MemberMessages {}

class _MemberZh extends AppLocalizationsZh with _MemberMessages {}

String _withArgument(String Function(Object) message, Object argument) {
  const marker = '\u0000';
  return brandMessage(message(marker)).replaceAll(marker, argument.toString());
}

mixin _MemberMessages on AppLocalizations {
  @override
  String coreBlockedByPolicyTip(Object code) =>
      _withArgument(super.coreBlockedByPolicyTip, code);

  @override
  String get coreBlockedBySmartAppControlTip =>
      brandMessage(super.coreBlockedBySmartAppControlTip);

  @override
  String get disclaimerDesc => brandMessage(super.disclaimerDesc);

  @override
  String get helperCorruptTip => brandMessage(super.helperCorruptTip);

  @override
  String get initFailedTip => brandMessage(super.initFailedTip);

  @override
  String mitmClientSourceRisk(Object addresses) =>
      _withArgument(super.mitmClientSourceRisk, addresses);

  @override
  String mitmDecryptHostTip(Object host) =>
      _withArgument(super.mitmDecryptHostTip, host);

  @override
  String get mitmEnableTip => brandMessage(super.mitmEnableTip);

  @override
  String get mitmInstallSystemCaTip =>
      brandMessage(super.mitmInstallSystemCaTip);

  @override
  String get mitmNoCertificateTip => brandMessage(super.mitmNoCertificateTip);

  @override
  String mitmOldSystemCertificateLeftTip(Object name) =>
      _withArgument(super.mitmOldSystemCertificateLeftTip, name);

  @override
  String get mitmRemoveSystemCertificateTip =>
      brandMessage(super.mitmRemoveSystemCertificateTip);

  @override
  String get mitmSkipAppOnly => brandMessage(super.mitmSkipAppOnly);

  @override
  String get mitmSkipDeviceRule => brandMessage(super.mitmSkipDeviceRule);

  @override
  String get mitmSkipManagedCa => brandMessage(super.mitmSkipManagedCa);

  @override
  String get mitmSkipReflect => brandMessage(super.mitmSkipReflect);

  @override
  String get regenerateCertificateTip =>
      brandMessage(super.regenerateCertificateTip);

  @override
  String get sendFromPhonePageTitle =>
      brandMessage(super.sendFromPhonePageTitle);

  @override
  String get sendFromPhonePermissionDenied =>
      brandMessage(super.sendFromPhonePermissionDenied);

  @override
  String get shareQrcodeTip => brandMessage(super.shareQrcodeTip);

  @override
  String get tailnetStartHint => brandMessage(super.tailnetStartHint);

  @override
  String get tailnetSuspendedDesc => brandMessage(super.tailnetSuspendedDesc);

  @override
  String get updateInstallPermissionDesc =>
      brandMessage(super.updateInstallPermissionDesc);

  @override
  String get updateRestartTip => brandMessage(super.updateRestartTip);
}
