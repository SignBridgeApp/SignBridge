import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
// The public API only moves tensors through nested Lists; the decoder caches are megabytes per step, so tensors
// are built on and read from native memory directly.
// ignore: implementation_imports
import 'package:onnxruntime/src/bindings/onnxruntime_bindings_generated.dart' as bg;
import 'package:onnxruntime/onnxruntime.dart';

import 'backend.dart';

typedef _CreateTensor = bg.OrtStatusPtr Function(
  ffi.Pointer<bg.OrtMemoryInfo>,
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Int64>,
  int,
  int,
  ffi.Pointer<ffi.Pointer<bg.OrtValue>>,
);

/// A tensor over memory owned by Dart, released with [dispose].
class _Tensor {
  _Tensor._(this.value, this._data);

  final OrtValueTensor value;
  final ffi.Pointer<ffi.Void> _data;

  factory _Tensor._create(ffi.Pointer<ffi.Void> data, int bytes, List<int> shape, ONNXTensorElementDataType type) {
    final api = OrtEnv.instance.ortApiPtr.ref;
    final shapePtr = calloc<ffi.Int64>(shape.length);
    for (var i = 0; i < shape.length; i++) {
      shapePtr[i] = shape[i];
    }
    final infoPtr = calloc<ffi.Pointer<bg.OrtMemoryInfo>>();
    OrtStatus.checkOrtStatus(api.AllocatorGetInfo.asFunction<
        bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtAllocator>, ffi.Pointer<ffi.Pointer<bg.OrtMemoryInfo>>)>()(
      OrtAllocator.instance.ptr,
      infoPtr,
    ));
    final valuePtr = calloc<ffi.Pointer<bg.OrtValue>>();
    OrtStatus.checkOrtStatus(
      api.CreateTensorWithDataAsOrtValue.asFunction<_CreateTensor>()(
        infoPtr.value,
        data,
        bytes,
        shapePtr,
        shape.length,
        type.value,
        valuePtr,
      ),
    );
    final tensor = _Tensor._(OrtValueTensor(valuePtr.value), data);
    calloc.free(shapePtr);
    calloc.free(infoPtr);
    calloc.free(valuePtr);
    return tensor;
  }

  factory _Tensor.float32(Float32List values, List<int> shape) {
    final ptr = calloc<ffi.Float>(values.isEmpty ? 1 : values.length);
    ptr.asTypedList(values.length).setAll(0, values);
    return _Tensor._create(ptr.cast(), values.length * 4, shape, ONNXTensorElementDataType.float);
  }

  factory _Tensor.int64(Int64List values, List<int> shape) {
    final ptr = calloc<ffi.Int64>(values.length);
    ptr.asTypedList(values.length).setAll(0, values);
    return _Tensor._create(ptr.cast(), values.length * 8, shape, ONNXTensorElementDataType.int64);
  }

  /// A source attention mask where nothing is masked out (`true` means masked in Sockeye's graphs).
  factory _Tensor.unmasked(List<int> shape) {
    final count = shape.fold<int>(1, (a, b) => a * b);
    return _Tensor._create(calloc<ffi.Uint8>(count).cast(), count, shape, ONNXTensorElementDataType.bool);
  }

  void dispose() {
    value.release();
    calloc.free(_data);
  }
}

Float32List _readFloats(OrtValue? value, int count) {
  final pp = calloc<ffi.Pointer<ffi.Void>>();
  OrtStatus.checkOrtStatus(OrtEnv.instance.ortApiPtr.ref.GetTensorMutableData.asFunction<
      bg.OrtStatusPtr Function(ffi.Pointer<bg.OrtValue>, ffi.Pointer<ffi.Pointer<ffi.Void>>)>()(value!.ptr, pp));
  final copy = Float32List.fromList(pp.value.cast<ffi.Float>().asTypedList(count));
  calloc.free(pp);
  return copy;
}

/// Runs the exported encoder/decoder graphs with ONNX Runtime. Create and use it on a single isolate.
class OrtBackend implements TranslationBackend {
  OrtBackend({
    required String encoderPath,
    required String decoderPath,
    required this.targetSize,
    required this.factorSizes,
    int threads = 2,
  }) {
    OrtEnv.instance.init();
    _options = OrtSessionOptions()..setIntraOpNumThreads(threads);
    _encoder = OrtSession.fromFile(File(encoderPath), _options);
    _decoder = OrtSession.fromFile(File(decoderPath), _options);
  }

  final int targetSize;
  final List<int> factorSizes;

  late final OrtSessionOptions _options;
  late final OrtSession _encoder;
  late final OrtSession _decoder;
  final _runOptions = OrtRunOptions();

  @override
  EncoderOutput encode(Int64List sourceIds) {
    final n = sourceIds.length;
    final ids = _Tensor.int64(sourceIds, [1, n, 1]);
    final valid = _Tensor.int64(Int64List.fromList([n, n]), [1, 2]);
    final outputs = _encoder.run(_runOptions, {'src_ids': ids.value, 'valid_length': valid.value});
    // outputs[0] is the source mask, which has nothing masked for an unpadded single sentence.
    final kv = [
      for (var i = 0; i < decoderLayers; i++) _readFloats(outputs[1 + i], n * kvWidth),
    ];
    for (final o in outputs) {
      o?.release();
    }
    ids.dispose();
    valid.dispose();
    return EncoderOutput(n, kv);
  }

  @override
  DecoderSession startDecoding(EncoderOutput encoded, int beams) => _OrtDecoderSession(this, encoded, beams);

  @override
  void close() {
    _runOptions.release();
    _encoder.release();
    _decoder.release();
    _options.release();
  }
}

class _OrtDecoderSession implements DecoderSession {
  _OrtDecoderSession(this._backend, EncoderOutput encoded, this._beams) {
    final n = encoded.sourceLength;
    _mask = _Tensor.unmasked([_beams, 8, 1, n]);
    for (final kv in encoded.kv) {
      // Same cross-attention keys/values for every beam: [n][1024] -> [n][beams][1024].
      final tiled = Float32List(n * _beams * kvWidth);
      for (var t = 0; t < n; t++) {
        for (var b = 0; b < _beams; b++) {
          tiled.setRange((t * _beams + b) * kvWidth, (t * _beams + b + 1) * kvWidth, kv, t * kvWidth);
        }
      }
      _encKv.add(_Tensor.float32(tiled, [n, _beams, kvWidth]));
    }
  }

  final OrtBackend _backend;
  final int _beams;
  late final _Tensor _mask;
  final List<_Tensor> _encKv = [];

  @override
  StepOutput step(Int64List words, int step, List<Float32List> selfKv) {
    final steps = selfKv[0].length ~/ (_beams * kvWidth);
    final temp = <_Tensor>[
      _Tensor.int64(words, [_beams, 5]),
      _Tensor.int64(Int64List(_beams)..fillRange(0, _beams, step), [_beams, 1]),
      for (final kv in selfKv) _Tensor.float32(kv, [steps, _beams, kvWidth]),
    ];
    final inputs = <String, OrtValue>{
      'step_input': temp[0].value,
      'step': temp[1].value,
      'src_mask': _mask.value,
      for (var i = 0; i < decoderLayers; i++) 'enc_kv_$i': _encKv[i].value,
      for (var i = 0; i < decoderLayers; i++) 'self_kv_$i': temp[2 + i].value,
    };
    final outputs = _backend._decoder.run(_backend._runOptions, inputs);

    final logits = _readFloats(outputs[0], _beams * _backend.targetSize);
    final factors = [
      for (var f = 0; f < factorCount; f++) _readFloats(outputs[1 + f], _beams * _backend.factorSizes[f]),
    ];
    final newKv = [
      for (var i = 0; i < decoderLayers; i++) _readFloats(outputs[1 + factorCount + i], (steps + 1) * _beams * kvWidth),
    ];
    for (final o in outputs) {
      o?.release();
    }
    for (final t in temp) {
      t.dispose();
    }
    return StepOutput(logits, factors, newKv);
  }

  @override
  void close() {
    _mask.dispose();
    for (final t in _encKv) {
      t.dispose();
    }
  }
}
