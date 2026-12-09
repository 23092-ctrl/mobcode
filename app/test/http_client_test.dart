import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobcode/run/http_client.dart';

void main() {
  const file = '''
@host = http://127.0.0.1:{{port}}
@port = 8080
@token = abc

### Liste des utilisateurs
GET {{host}}/users
  ?page=2
  &limit=10
Authorization: Bearer {{token}}

### Créer
# @name create
POST {{host}}/users HTTP/1.1
Content-Type: application/json

{"name": "Ada", "id": "{{\$guid}}"}

###
DELETE {{host}}/users/1
''';

  test('parse: variables, names, query continuation, headers, body', () {
    final r = parseHttpFile(file);
    expect(r.length, 3);
    expect(r[0].name, 'Liste des utilisateurs');
    expect(r[0].url, 'http://127.0.0.1:8080/users?page=2&limit=10');
    expect(r[0].headers, [('Authorization', 'Bearer abc')]);
    expect(r[1].name, 'create');
    expect(r[1].method, 'POST');
    final body = jsonDecode(r[1].body) as Map;
    expect(body['name'], 'Ada');
    expect(body['id'], matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4')));
    expect(r[2].method, 'DELETE');
    expect(requestAtLine(r, r[1].line + 3), r[1], reason: 'cursor in the body picks its request');
  });

  test('send: real round trip, JSON pretty-printed', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'method': req.method, 'echo': body, 'auth': req.headers.value('authorization')}));
      await req.response.close();
    });
    addTearDown(() => server.close(force: true));
    final reqs = parseHttpFile(file.replaceAll('@port = 8080', '@port = ${server.port}'));
    final res = await sendHttp(reqs[1]);
    expect(res.status, 200);
    expect(res.prettyBody, contains('\n  "method": "POST"'));
    expect(jsonDecode(res.body)['echo'], contains('Ada'));
    final get = await sendHttp(reqs[0]);
    expect(jsonDecode(get.body)['auth'], 'Bearer abc');
  });
}
