import 'User.dart';

class Login {
  const Login({
    required this.user,
    required this.tokens,
  });

  factory Login.fromJson(dynamic json) {
    // A missing token must fail the login, not be saved as the string "null".
    final tokens = json['tokens']?.toString() ?? '';
    if (tokens.isEmpty || tokens == 'null') {
      throw const FormatException('Login failed: the server returned no token.');
    }
    return Login(user: User.fromJson(json['user']), tokens: tokens);
  }

  final User user;
  final String tokens;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    map['user'] = user.toJson();
    map['tokens'] = tokens;
    return map;
  }
}
