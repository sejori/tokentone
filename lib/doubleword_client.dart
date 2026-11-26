import 'dart:convert';

import 'package:http/http.dart' as http;

const doublewordBaseUrl = 'https://api.doubleword.ai/v1';

class DoublewordException implements Exception {
  DoublewordException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      statusCode == null ? message : 'HTTP $statusCode: $message';
}

class ChatMessage {
  const ChatMessage(this.role, this.content);

  final String role;
  final String content;

  Map<String, String> toJson() => {'role': role, 'content': content};
}

/// Minimal client for Doubleword's OpenAI-compatible real-time API.
class DoublewordClient {
  DoublewordClient({
    required this.apiKey,
    this.baseUrl = doublewordBaseUrl,
    http.Client Function()? clientFactory,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final String apiKey;
  final String baseUrl;
  final http.Client Function() _clientFactory;

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $apiKey',
    'Content-Type': 'application/json',
  };

  /// Model IDs available to this key, sorted.
  Future<List<String>> listModels() async {
    final client = _clientFactory();
    try {
      final res = await client.get(
        Uri.parse('$baseUrl/models'),
        headers: _headers,
      );
      if (res.statusCode != 200) {
        throw DoublewordException(
          _errorMessage(res.body),
          statusCode: res.statusCode,
        );
      }
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final ids = [
        for (final m in body['data'] as List) (m as Map)['id'] as String,
      ]..sort();
      return ids;
    } finally {
      client.close();
    }
  }

  /// Streams the assistant's reply as content deltas.
  ///
  /// Reasoning (`reasoning_content`) is never yielded: it must not be spoken.
  /// Cancelling the subscription closes the HTTP connection, which stops
  /// generation upstream.
  Stream<String> streamChat({
    required String model,
    required List<ChatMessage> messages,
  }) async* {
    final client = _clientFactory();
    try {
      final req = http.Request('POST', Uri.parse('$baseUrl/chat/completions'))
        ..headers.addAll(_headers)
        ..headers['Accept'] = 'text/event-stream'
        ..body = jsonEncode({
          'model': model,
          'stream': true,
          'messages': [for (final m in messages) m.toJson()],
        });
      final res = await client.send(req);
      if (res.statusCode != 200) {
        final body = await res.stream.bytesToString();
        throw DoublewordException(
          _errorMessage(body),
          statusCode: res.statusCode,
        );
      }

      final lines = res.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') return;
        final event = jsonDecode(data) as Map<String, dynamic>;
        if (event['error'] != null) {
          throw DoublewordException(_errorMessage(data));
        }
        final choices = event['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final delta = (choices.first as Map)['delta'] as Map?;
        final content = delta?['content'];
        if (content is String && content.isNotEmpty) yield content;
      }
    } finally {
      client.close();
    }
  }

  static String _errorMessage(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final err = decoded['error'];
        if (err is Map && err['message'] is String) return err['message'];
        if (err is String) return err;
        if (decoded['message'] is String) return decoded['message'];
      }
    } on FormatException {
      // Not JSON; fall through.
    }
    return body.isEmpty ? 'Request failed' : body;
  }
}
