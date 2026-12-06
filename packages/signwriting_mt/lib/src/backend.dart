import 'dart:typed_data';

const decoderLayers = 6;
const kvWidth = 1024;
const factorCount = 4;

/// Encoder result for one source sentence (batch of one).
class EncoderOutput {
  EncoderOutput(this.sourceLength, this.kv);

  final int sourceLength;

  /// Cross-attention keys and values per decoder layer, time-major: `[sourceLength][1024]`.
  final List<Float32List> kv;
}

class StepOutput {
  StepOutput(this.logits, this.factorLogits, this.selfKv);

  /// `[beams][targetVocab]`
  final Float32List logits;

  /// Four `[beams][factorVocab]` arrays.
  final List<Float32List> factorLogits;

  /// Self-attention caches after this step, `[time + 1][beams][1024]` per layer.
  final List<Float32List> selfKv;
}

/// One search over one sentence, with `beams` hypotheses decoded as a batch.
abstract class DecoderSession {
  /// [words] is `[beams][5]` (primary + 4 factors) from the previous step, [step] the 0-based position and
  /// [selfKv] the caches from the previous step (empty arrays at step 0).
  StepOutput step(Int64List words, int step, List<Float32List> selfKv);

  void close();
}

abstract class TranslationBackend {
  EncoderOutput encode(Int64List sourceIds);

  DecoderSession startDecoding(EncoderOutput encoded, int beams);

  void close();
}
