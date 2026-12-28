import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'ffi.dart';

final _request = dl.lookupFunction<Void Function(Int64, Pointer<Utf8>), void Function(int, Pointer<Utf8>)>('appflowy_meetings_request');

Future<Map<String, dynamic>> requestMeetings(Map<String, Object?> request) async {
  final port = ReceivePort();
  final payload = jsonEncode(request).toNativeUtf8();
  try {
    _request(port.sendPort.nativePort, payload);
    final response = await port.first.timeout(const Duration(seconds: 10));
    return jsonDecode(response as String) as Map<String, dynamic>;
  } finally {
    calloc.free(payload);
    port.close();
  }
}
