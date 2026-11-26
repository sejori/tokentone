import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tokentone/doubleword_client.dart';

String sse(List<Map<String, dynamic>> events) =>
    '${events.map((e) => 'data: ${jsonEncode(e)}\n\n').join()}data: [DONE]\n\n';

Map<String, dynamic> delta(Map<String, dynamic> d) => {
  'choices': [
    {'index': 0, 'delta': d},
  ],
};

void main() {
  test('streams content and never reasoning', () async {
    late http.Request seen;
    final client = DoublewordClient(
      apiKey: 'k',
      clientFactory: () => MockClient.streaming((req, body) async {
        seen = req as http.Request;
        final payload = sse([
          delta({'role': 'assistant'}),
          delta({'reasoning_content': 'hidden'}),
          delta({'content': 'Hi'}),
          delta({'content': ' there.'}),
          {
            'choices': [],
            'usage': {'total_tokens': 3},
          },
        ]);
        // Split mid-line to exercise line reassembly.
        final bytes = utf8.encode(payload);
        return http.StreamedResponse(
          Stream.fromIterable([bytes.sublist(0, 37), bytes.sublist(37)]),
          200,
        );
      }),
    );

    final out = await client
        .streamChat(model: 'm', messages: [const ChatMessage('user', 'hi')])
        .toList();

    expect(out, ['Hi', ' there.']);
    expect(
      seen.url.toString(),
      'https://api.doubleword.ai/v1/chat/completions',
    );
    expect(seen.headers['Authorization'], 'Bearer k');
    final body = jsonDecode(seen.body);
    expect(body['stream'], true);
    expect(body['model'], 'm');
  });

  test('surfaces API errors with their message', () async {
    final client = DoublewordClient(
      apiKey: 'bad',
      clientFactory: () => MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {'message': 'Invalid API key'},
          }),
          401,
        ),
      ),
    );
    expect(
      client.streamChat(model: 'm', messages: []).toList(),
      throwsA(
        isA<DoublewordException>()
            .having((e) => e.statusCode, 'status', 401)
            .having((e) => e.message, 'message', 'Invalid API key'),
      ),
    );
  });

  test('lists models sorted', () async {
    final client = DoublewordClient(
      apiKey: 'k',
      clientFactory: () => MockClient((req) async {
        expect(req.url.path, '/v1/models');
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'zeta'},
              {'id': 'alpha'},
            ],
          }),
          200,
        );
      }),
    );
    expect(await client.listModels(), ['alpha', 'zeta']);
  });
}
