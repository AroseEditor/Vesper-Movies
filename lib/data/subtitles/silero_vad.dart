
import 'dart:math' as math;
import 'dart:typed_data';

class SileroVad {
  SileroVad._(this.window, this._basis, this._conv, this._wih, this._bih, this._whh, this._bhh, this._wOut, this._bOut, this._hidden);

  final int window;
  final Float32List _basis;
  final List<_Conv> _conv;
  final Float32List _wih, _bih, _whh, _bhh;
  final Float32List _wOut;
  final double _bOut;
  final int _hidden;

  static const _magic = 0x67676d6c;

  factory SileroVad.parse(Uint8List bytes) {
    final d = ByteData.sublistView(bytes);
    var at = 0;
    int i32() {
      final v = d.getInt32(at, Endian.little);
      at += 4;
      return v;
    }

    if (d.getUint32(0, Endian.little) != _magic) throw const FormatException('not a ggml Silero model');
    at = 4;
    final typeLength = i32();
    at += typeLength + 12;
    final window = i32();
    i32();
    final layers = i32();
    if (layers != 4) throw FormatException('expected 4 encoder layers, found $layers');
    final shapes = [for (var l = 0; l < layers; l++) (i32(), i32(), i32())];
    final lstmIn = i32(), hidden = i32();
    at += 8;
    if (lstmIn != 128) throw FormatException('unexpected LSTM input size $lstmIn');

    final tensors = <String, Float32List>{};
    while (at + 12 <= bytes.length) {
      final dims = i32(), nameLength = i32(), type = i32();
      var count = 1;
      for (var k = 0; k < dims; k++) {
        count *= i32();
      }
      final name = String.fromCharCodes(bytes, at, at + nameLength);
      at += nameLength;
      final values = Float32List(count);
      if (type == 0) {
        for (var k = 0; k < count; k++, at += 4) {
          values[k] = d.getFloat32(at, Endian.little);
        }
      } else if (type == 1) {
        for (var k = 0; k < count; k++, at += 2) {
          values[k] = _half(d.getUint16(at, Endian.little));
        }
      } else {
        throw FormatException('tensor $name has type $type');
      }
      tensors[name] = values;
    }
    Float32List t(String name) => tensors['_model.$name'] ?? (throw FormatException('missing $name'));
    return SileroVad._(
      window,
      t('stft.forward_basis_buffer'),
      [
        for (var l = 0; l < layers; l++)
          _Conv(t('encoder.$l.reparam_conv.weight'), t('encoder.$l.reparam_conv.bias'), shapes[l].$1, shapes[l].$2, shapes[l].$3, l == 1 || l == 2 ? 2 : 1),
      ],
      t('decoder.rnn.weight_ih'),
      t('decoder.rnn.bias_ih'),
      t('decoder.rnn.weight_hh'),
      t('decoder.rnn.bias_hh'),
      t('decoder.decoder.2.weight'),
      t('decoder.decoder.2.bias')[0],
      hidden,
    );
  }

  Float32List probabilities(Float32List pcm) {
    final n = (pcm.length + window - 1) ~/ window;
    final out = Float32List(n);
    const pad = 64, fft = 256, hop = 128, bins = 129;
    final padded = Float32List(window + 2 * pad);
    final frames = (padded.length - fft) ~/ hop + 1;
    final spectrum = Float32List(bins * frames);
    final h = Float32List(_hidden), c = Float32List(_hidden);
    final gates = Float32List(4 * _hidden);
    final x = Float32List(_hidden);
    for (var w = 0; w < n; w++) {
      final from = w * window;
      for (var k = 0; k < window; k++) {
        final s = from + k;
        padded[pad + k] = s < pcm.length ? pcm[s] : 0;
      }
      for (var k = 0; k < pad; k++) {
        padded[pad - 1 - k] = padded[pad + 1 + k];
        padded[pad + window + k] = padded[pad + window - 2 - k];
      }
      for (var b = 0; b < bins; b++) {
        final re = b * fft, im = (b + bins) * fft;
        for (var f = 0; f < frames; f++) {
          final o = f * hop;
          var r = 0.0, i = 0.0;
          for (var k = 0; k < fft; k++) {
            final v = padded[o + k];
            r += _basis[re + k] * v;
            i += _basis[im + k] * v;
          }
          spectrum[b * frames + f] = math.sqrt(r * r + i * i);
        }
      }
      var cur = spectrum;
      var length = frames;
      for (final layer in _conv) {
        (cur, length) = layer.run(cur, length);
      }
      for (var k = 0; k < _hidden; k++) {
        x[k] = cur[k * length];
      }
      for (var g = 0; g < 4 * _hidden; g++) {
        var s = _bih[g] + _bhh[g];
        final row = g * _hidden;
        for (var k = 0; k < _hidden; k++) {
          s += _wih[row + k] * x[k] + _whh[row + k] * h[k];
        }
        gates[g] = s;
      }
      var p = _bOut;
      for (var k = 0; k < _hidden; k++) {
        final ig = _sigmoid(gates[k]);
        final fg = _sigmoid(gates[_hidden + k]);
        final cg = _tanh(gates[2 * _hidden + k]);
        final og = _sigmoid(gates[3 * _hidden + k]);
        c[k] = fg * c[k] + ig * cg;
        h[k] = og * _tanh(c[k]);
        if (h[k] > 0) p += _wOut[k] * h[k];
      }
      out[w] = _sigmoid(p);
    }
    return out;
  }

  Uint8List detectSpeech(Int16List pcm) {
    final f = Float32List(pcm.length);
    for (var i = 0; i < pcm.length; i++) {
      f[i] = pcm[i] / 32768;
    }
    return speechFrom(probabilities(f), pcm.length / 16000, window / 16000);
  }

  static double _sigmoid(double v) => 1 / (1 + math.exp(-v));
  static double _tanh(double v) {
    if (v > 20) return 1;
    if (v < -20) return -1;
    final e = math.exp(2 * v);
    return (e - 1) / (e + 1);
  }

  static double _half(int h) {
    final sign = (h & 0x8000) != 0 ? -1.0 : 1.0;
    final exp = (h >> 10) & 0x1f, frac = h & 0x3ff;
    if (exp == 0) return sign * frac * math.pow(2, -24).toDouble();
    if (exp == 31) return frac == 0 ? sign * double.infinity : double.nan;
    return sign * (1 + frac / 1024) * math.pow(2, exp - 15).toDouble();
  }
}

Uint8List speechFrom(Float32List probs, double seconds, double step, {double threshold = .5}) {
  final out = Uint8List((seconds * 100).ceil());
  final low = threshold - .15;
  const minSpeech = .25, minSilence = .1, pad = .03;
  double? start;
  double? quietSince;
  void mark(double a, double b) {
    if (b - a < minSpeech) return;
    final i0 = math.max(0, ((a - pad) * 100).floor()), i1 = math.min(out.length, ((b + pad) * 100).ceil());
    for (var i = i0; i < i1; i++) {
      out[i] = 1;
    }
  }

  for (var i = 0; i < probs.length; i++) {
    final t = i * step, p = probs[i];
    if (p >= threshold) {
      start ??= t;
      quietSince = null;
    } else if (start != null && p < low) {
      quietSince ??= t;
      if (t + step - quietSince >= minSilence) {
        mark(start, quietSince);
        start = null;
        quietSince = null;
      }
    }
  }
  if (start != null) mark(start, quietSince ?? probs.length * step);
  return out;
}

class _Conv {
  _Conv(this.w, this.b, this.inputs, this.outputs, this.kernel, this.stride);
  final Float32List w;
  final Float32List b;
  final int inputs, outputs, kernel, stride;

  (Float32List, int) run(Float32List x, int length) {
    const pad = 1;
    final outLength = (length + 2 * pad - kernel) ~/ stride + 1;
    final y = Float32List(outputs * outLength);
    for (var o = 0; o < outputs; o++) {
      for (var t = 0; t < outLength; t++) {
        var s = b[o];
        final base = t * stride - pad;
        for (var i = 0; i < inputs; i++) {
          final wRow = (o * inputs + i) * kernel, xRow = i * length;
          for (var k = 0; k < kernel; k++) {
            final at = base + k;
            if (at >= 0 && at < length) s += w[wRow + k] * x[xRow + at];
          }
        }
        y[o * outLength + t] = s > 0 ? s : 0;
      }
    }
    return (y, outLength);
  }
}
