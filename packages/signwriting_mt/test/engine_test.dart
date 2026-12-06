// Needs the ONNX Runtime shared library on the loader path, e.g.
//   LD_LIBRARY_PATH=$(dirname $(find ~/.pub-cache -name 'libonnxruntime.so.*' | head -1)) flutter test
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:signwriting_mt/signwriting_mt.dart';

void main() {
  final fixtures = jsonDecode(File('test/fixtures/parity.json').readAsStringSync()) as Map<String, dynamic>;
  final cases = (fixtures['translate'] as List).cast<Map<String, dynamic>>();
  final ld = Platform.environment['LD_LIBRARY_PATH'] ?? '';
  final hasRuntime = ld.split(':').any((d) => d.isNotEmpty && Directory(d).listSync().any((f) => f.path.contains('libonnxruntime')));

  // SW_MODELS=<dir with encoder.onnx/decoder.onnx> swaps in other graphs, e.g. the fp32 ones.
  final models = Platform.environment['SW_MODELS'] ?? 'assets';

  late final SignWritingEngine engine;
  setUpAll(() {
    final vocab = Vocabularies(File('assets/vocab_src.json').readAsStringSync(), File('assets/vocab_trg.json').readAsStringSync());
    engine = SignWritingEngine(
      tokenizer: Cl100kTokenizer.fromGzip(Uint8List.fromList(File('assets/cl100k_base.tiktoken.gz').readAsBytesSync())),
      vocabularies: vocab,
      backend: OrtBackend(
        encoderPath: '$models/encoder.onnx',
        decoderPath: '$models/decoder.onnx',
        targetSize: vocab.targetSize,
        factorSizes: vocab.factorSizes,
        threads: 4,
      ),
    );
  });

  // The packaged graphs are int8, so FSW differs from fp32 Sockeye in places; the numbers are reported, not asserted
  // as exact. tools/signwriting_export/eval_quality.py measures the similarity (0.90 vs upstream beam 5).
  test('translates every fixture sentence and reports agreement with sockeye', () {
    if (!hasRuntime) {
      markTestSkipped('libonnxruntime not on LD_LIBRARY_PATH');
      return;
    }
    var exact1 = 0, exact5 = 0;
    final watch = Stopwatch();
    for (final c in cases) {
      final text = c['text'] as String;
      watch.start();
      final b5 = engine.translate(text, beam: 5);
      watch.stop();
      final b1 = engine.translate(text, beam: 1);
      expect(b5, startsWith('M'), reason: text);
      expect(b5, matches(RegExp(r'^[MBLRS0-9a-fx ]+$')), reason: text);
      if (b1 == c['beam1']) exact1++;
      if (b5 == c['beam5']) exact5++;
    }
    // ignore: avoid_print
    print('exact vs sockeye fp32: beam1 $exact1/${cases.length}, beam5 $exact5/${cases.length}; '
        'beam5 ${watch.elapsedMilliseconds ~/ cases.length} ms/sentence');
    expect(exact5, greaterThan(cases.length ~/ 3));
  });
}
