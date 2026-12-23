/// The checks the signed-out screens run before calling the API: the same rules and messages as the Expo app's zod
/// schemas (expoPrintbotApp app/(public)/signupUser.tsx, signupVendor.tsx, requestResetPassword.tsx,
/// confirmResetPassword.tsx, twoFactor.tsx). Field names are the API's, so a form's values go straight into the payload.
library;

/// One check on a field's value; returns the message when it fails.
typedef Rule = String? Function(String value);

/// zod 4's `z.string().email()` pattern.
final emailPattern = RegExp(r"^(?:[A-Za-z0-9_'+\-]+\.)*[A-Za-z0-9_'+\-]*[A-Za-z0-9_+-]@(?:[A-Za-z0-9][A-Za-z0-9\-]*\.)+[A-Za-z]{2,}$");

final _phone = RegExp(r'^\+?\d[\d\s-]{8,}$');
final _username = RegExp(r'^[a-zA-Z0-9._-]+$');
final _pincode = RegExp(r'^\d{6}$');
final _accountNumber = RegExp(r'^\d{6,18}$');
final _ifsc = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$', caseSensitive: false);
final _swift = RegExp(r'^[A-Z]{6}[A-Z0-9]{2}([A-Z0-9]{3})?$', caseSensitive: false);
final _gstin = RegExp(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$');
final _pan = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]{1}$');

Rule minLength(int length, String message) => (value) => value.length >= length ? null : message;
Rule matches(RegExp pattern, String message) => (value) => pattern.hasMatch(value) ? null : message;
Rule email(String message) => matches(emailPattern, message);

/// Empty is fine; anything typed must match (zod `.refine((v) => !v || re.test(v))`).
Rule optionalMatches(RegExp pattern, String message) => (value) => value.isEmpty || pattern.hasMatch(value) ? null : message;

/// A field's checks, run in order on the trimmed value (zod `.trim()`), except passwords, which are taken as typed.
class FieldRules {
  const FieldRules(this.field, this.rules, {this.trim = true});
  final String field;
  final List<Rule> rules;
  final bool trim;
}

/// Runs a schema over the form's values: the first failing message for each field (as the Expo screens keep the first
/// zod issue per field). Empty when everything passes.
Map<String, String> validate(List<FieldRules> schema, Map<String, String> values) {
  final errors = <String, String>{};
  for (final spec in schema) {
    final raw = values[spec.field] ?? '';
    final value = spec.trim ? raw.trim() : raw;
    for (final rule in spec.rules) {
      final message = rule(value);
      if (message != null) {
        errors[spec.field] = message;
        break;
      }
    }
  }
  return errors;
}

// ---- Shared field rules ----------------------------------------------------------------------------------------

final _firstName = FieldRules('first_name', [minLength(1, 'Enter your first name.')]);
final _lastName = FieldRules('last_name', [minLength(1, 'Enter your last name.')]);
final _email = FieldRules('email', [email('Enter a valid email.')]);
final _phoneNumber = FieldRules('phone', [matches(_phone, 'Enter a valid phone number.')]);
final _password = FieldRules('password', [minLength(8, 'Use at least 8 characters.')], trim: false);
final _usernameRules = FieldRules('username', [minLength(3, 'At least 3 characters.'), matches(_username, 'Letters, numbers, dots and dashes only.')]);

// ---- Customer sign-up (signupUser.tsx) -------------------------------------------------------------------------

/// Step 1: name, email, phone, password.
final userStepOne = [_firstName, _lastName, _email, _phoneNumber, _password];

/// Step 1 of a Google sign-up: the same without a password (the account signs in with Google).
final userStepOneGoogle = [_firstName, _lastName, _email, _phoneNumber];

/// Step 2: username and address.
final userStepTwo = [
  _usernameRules,
  FieldRules('address', [minLength(3, 'Enter your area or street.')]),
  FieldRules('city', [minLength(2, 'Enter your city.')]),
  FieldRules('state', [minLength(2, 'Enter your state.')]),
  FieldRules('pincode', [matches(_pincode, 'Enter a 6-digit pincode.')]),
];

/// The part of an email before the @, cleaned into a username ("Asha.K+print@x.in" → "asha.kprint").
String suggestUsername(String email) => email.split('@').first.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '').toLowerCase();

/// `POST /auth/signup/user`.
Map<String, Object> userSignupPayload(Map<String, String> form) {
  String v(String key) => (form[key] ?? '').trim();
  return {
    'first_name': v('first_name'),
    'middle_name': '',
    'last_name': v('last_name'),
    'username': v('username'),
    'email': v('email'),
    'phone': v('phone'),
    'address': v('address'),
    'city': v('city'),
    'state': v('state'),
    'pincode': v('pincode'),
    'country': 'India',
    'password': form['password'] ?? '',
  };
}

// ---- Shop sign-up (signupVendor.tsx) ---------------------------------------------------------------------------

/// Every field of the shop form, in the order the three steps show them.
const vendorFields = [
  'first_name', 'last_name', 'email', 'phone', 'username', 'password', //
  'business_legal_name', 'phone_contact', 'email_contact', 'email_legal', 'phone_legal',
  'address_line_1', 'address_line_2', 'city', 'pincode', 'state',
  'bank_account_holder_name', 'bank_account_number', 'bank_ifsc_code', 'bank_swift_code', 'bank_branch_address', 'gstin', 'pan_number',
];

/// Step 1: about you.
final ownerSchema = [_firstName, _lastName, _email, _phoneNumber, _usernameRules, _password];

/// The owner step of a Google sign-up: no password.
final ownerSchemaGoogle = [_firstName, _lastName, _email, _phoneNumber, _usernameRules];

/// Step 2: the shop, its contacts and address.
final shopSchema = [
  FieldRules('business_legal_name', [minLength(2, 'Enter the shop or business name.')]),
  FieldRules('phone_contact', [matches(_phone, 'Enter the shop phone number.')]),
  FieldRules('email_contact', [email('Enter a valid email.')]),
  FieldRules('email_legal', [email('Enter a valid email.')]),
  FieldRules('phone_legal', [matches(_phone, 'Enter a valid phone number.')]),
  FieldRules('address_line_1', [minLength(3, 'Enter the shop address.')]),
  FieldRules('city', [minLength(2, 'Enter the city.')]),
  FieldRules('state', [minLength(2, 'Enter the state.')]),
  FieldRules('pincode', [matches(_pincode, 'Enter a 6-digit pincode.')]),
];

/// Step 3: payouts and tax.
final bankSchema = [
  FieldRules('bank_account_holder_name', [minLength(2, 'Enter the account holder name.')]),
  FieldRules('bank_account_number', [matches(_accountNumber, 'Enter a valid account number.')]),
  FieldRules('bank_ifsc_code', [matches(_ifsc, 'IFSC looks like SBIN0001234.')]),
  FieldRules('bank_branch_address', [minLength(3, 'Enter the branch address.')]),
  FieldRules('bank_swift_code', [optionalMatches(_swift, 'SWIFT is 8 or 11 characters.')]),
  FieldRules('gstin', [matches(_gstin, 'GSTIN looks like 22AAAAA0000A1Z5.')]),
  FieldRules('pan_number', [matches(_pan, 'PAN looks like AAAAA0000A.')]),
];

String _or(String? value, String? fallback) => (value ?? '').isNotEmpty ? value! : (fallback ?? '');

/// The shop form with its contact defaults: the shop's email and phone default to the owner's, and the legal contact to
/// the shop's unless "Different legal contact details?" is on (Expo `shopValues`).
Map<String, String> vendorShopValues(Map<String, String> form, {required bool legalDifferent}) => {
      ...form,
      'email_contact': _or(form['email_contact'], form['email']),
      'phone_contact': _or(form['phone_contact'], form['phone']),
      'email_legal': legalDifferent ? (form['email_legal'] ?? '') : _or(form['email_contact'], form['email']),
      'phone_legal': legalDifferent ? (form['phone_legal'] ?? '') : _or(form['phone_contact'], form['phone']),
    };

/// `POST /auth/signup/vendor`: identifiers upper-cased, the payout cycle in days and the shop's position to 6 places.
Map<String, Object> vendorSignupPayload(
  Map<String, String> form, {
  required bool legalDifferent,
  required int payoutCycle,
  required double latitude,
  required double longitude,
}) {
  final values = vendorShopValues(form, legalDifferent: legalDifferent);
  String v(String key) => (values[key] ?? '').trim();
  return {
    'first_name': v('first_name'),
    'middle_name': '',
    'last_name': v('last_name'),
    'username': v('username'),
    'email': v('email'),
    'phone': v('phone'),
    'password': values['password'] ?? '',
    'address': v('address_line_1'),
    'city': v('city'),
    'state': v('state'),
    'pincode': v('pincode'),
    'country': 'India',
    'business_legal_name': v('business_legal_name'),
    'email_legal': v('email_legal'),
    'email_contact': v('email_contact'),
    'phone_legal': v('phone_legal'),
    'phone_contact': v('phone_contact'),
    'address_line_1': v('address_line_1'),
    'address_line_2': v('address_line_2'),
    'bank_account_holder_name': v('bank_account_holder_name'),
    'bank_account_number': v('bank_account_number'),
    'bank_ifsc_code': v('bank_ifsc_code').toUpperCase(),
    'bank_branch_address': v('bank_branch_address'),
    'bank_swift_code': v('bank_swift_code').toUpperCase(),
    'gstin': v('gstin').toUpperCase(),
    'pan_number': v('pan_number').toUpperCase(),
    // Payout cycle in days; sets the commission on this shop's orders (changeable later in Account).
    'settlement_period': payoutCycle,
    // The API validates these as numbers (contract: latitude + longitude together).
    'latitude': double.parse(latitude.toStringAsFixed(6)),
    'longitude': double.parse(longitude.toStringAsFixed(6)),
  };
}

/// A sign-up payload for `POST /auth/google/signup/user|vendor`: the same fields without the password (the API refuses
/// one there), plus the Google sign-up token and the email's verification token.
Map<String, Object> googleSignupPayload(Map<String, Object> payload, {required String googleToken, required String emailToken}) => {
      for (final entry in payload.entries)
        if (entry.key != 'password') entry.key: entry.value,
      'google_signup_token': googleToken,
      'email_verification_token': emailToken,
    };

// ---- Two-step code and password reset --------------------------------------------------------------------------

/// The digits of a typed or pasted code, at most [length] (CodeInput).
String sanitizeCode(String text, [int length = 6]) {
  final digits = text.replaceAll(RegExp(r'\D'), '');
  return digits.length > length ? digits.substring(0, length) : digits;
}

/// twoFactor.tsx: why a code can't be sent yet, or null.
String? twoFactorError(String challengeId, String code) {
  if (challengeId.isEmpty) return 'This sign-in has expired. Go back and sign in again.';
  if (!RegExp(r'^\d{6}$').hasMatch(code)) return 'Enter the 6-digit code.';
  return null;
}

/// A recovery code as typed: capitals and digits only, "ABCDE-FGHIJ" once there are more than five, at most ten.
String formatRecoveryCode(String text) {
  final raw = text.toUpperCase().replaceAll(RegExp(r'[^0-9A-Z]'), '');
  final ten = raw.length > 10 ? raw.substring(0, 10) : raw;
  return ten.length > 5 ? '${ten.substring(0, 5)}-${ten.substring(5)}' : ten;
}

/// Why a recovery code can't be sent yet, or null.
String? recoveryCodeError(String challengeId, String code) {
  if (challengeId.isEmpty) return 'This sign-in has expired. Go back and sign in again.';
  if (!RegExp(r'^[0-9A-Z]{5}-?[0-9A-Z]{5}$').hasMatch(code.trim().toUpperCase())) return 'Enter all 10 characters of a recovery code.';
  return null;
}

/// requestResetPassword.tsx: the email must look like one.
String? requestResetError(String email) => emailPattern.hasMatch(email.trim()) ? null : 'Enter the email you signed up with.';

/// confirmResetPassword.tsx: email, then the code, then the new password, one message at a time.
String? confirmResetError({required String email, required String code, required String password}) {
  if (!RegExp(r'\S+@\S+\.\S+').hasMatch(email.trim())) return 'Enter your account email.';
  if (code.length < 6) return 'Enter the 6-digit code from the email.';
  if (password.length < 8) return 'Use at least 8 characters for your new password.';
  return null;
}
