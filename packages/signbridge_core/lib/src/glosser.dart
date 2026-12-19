import 'dart:convert';
import 'dart:typed_data';

import 'tagger.dart';

enum SentenceType { statement, yesNoQuestion, whQuestion }

class GlossItem {
  const GlossItem(this.word, this.gloss);

  /// Surface text as spoken.
  final String word;

  /// Lexicon key when the word has a sign, otherwise the word itself (to be fingerspelled).
  final String gloss;

  @override
  String toString() => gloss;
}

class GlossSentence {
  GlossSentence(this.items, this.type, {this.negated = false});

  final List<GlossItem> items;
  final SentenceType type;
  final bool negated;

  List<String> get glosses => [for (final i in items) i.gloss];
}

class _Tok {
  _Tok(this.text, {String? lower}) : lower = lower ?? text.toLowerCase();

  final String text;
  String lower;
  String tag = '';

  /// Replaces the sign for this token (e.g. `would` -> `will`).
  String? gloss;

  /// Extra signs to place right after this one (`finish`, `more`).
  final List<String> after = [];

  bool get isVerb => tag.startsWith('VB');
  bool get isNoun => tag.startsWith('NN') || tag == 'PRP' || tag == 'CD';
}

class _Segment {
  _Segment(this.toks, this.kind);

  final List<_Tok> toks;

  /// main, coord, because, fronted (if/when/...), concessive (although)
  String kind;
}

/// English to ASL gloss converter. A part-of-speech tagger (NLTK's averaged perceptron, ported to Dart) feeds
/// rules for clause order, auxiliaries, modals, relative clauses, tense, comparatives, time and WH-questions,
/// in the spirit of upstream spoken-to-signed `text_to_gloss/rules.py` and `asl.py`. It does not parse; where
/// the structure is unclear it keeps English order.
class AslGlosser {
  AslGlosser(this.vocabulary, Map<String, String> lemmas, this._tagger) : _lemmas = lemmas;

  factory AslGlosser.fromJson(Iterable<String> vocabulary, String lemmaJson, Uint8List taggerGzip) => AslGlosser(
        vocabulary.where((w) => !w.startsWith('#')).toSet(),
        Map<String, String>.from(jsonDecode(lemmaJson) as Map),
        PosTagger.fromGzip(taggerGzip),
      );

  /// Lowercase lexicon words, including multiword phrases such as "thank you".
  final Set<String> vocabulary;
  final Map<String, String> _lemmas;
  final PosTagger _tagger;

  static const _wh = {'what', 'who', 'whom', 'where', 'when', 'why', 'how', 'which', 'whose'};
  static const _articles = {'a', 'an', 'the'};
  static const _copula = {'am', 'is', 'are', 'be', 'been', 'being', 'was', 'were'};
  static const _doAux = {'do', 'does', 'did'};
  static const _perfectAux = {'have', 'has', 'had'};
  static const _modalSign = {
    'would': 'will',
    'shall': 'will',
    'could': 'can',
    'might': 'maybe',
    'may': 'maybe',
  };
  static const _skip = {
    'of', 'at', 'just', 'very', 'really', 'also', 'so', 'than', 'then', 'as', 'by', 'about', 'it', 'its', 'some',
    'any', 'too', 'quite', 'rather', 'let', 'oh', 'um', 'uh', 'well', 'actually', 'still', 'yet', 'own',
  };
  static const _toAfterAdjective = {
    'nice', 'glad', 'happy', 'pleased', 'ready', 'easy', 'hard', 'difficult', 'afraid', 'scared', 'excited', 'sad',
    'proud', 'free', 'sorry', 'lucky', 'eager', 'willing',
  };
  static const _objectPronouns = {'me', 'you', 'him', 'her', 'us', 'them'};
  static const _negators = {'not', 'never', 'nobody', 'nothing', 'none', 'nowhere', 'neither'};
  static const _alias = {
    'he': 'she',
    'him': 'she',
    'hers': 'her',
    'us': 'we',
    'hi': 'hello',
    'hey': 'hello',
    'thanks': 'thank you',
    'thank': 'thank you',
    'okay': 'ok',
    'mom': 'mother',
    'mum': 'mother',
    'dad': 'father',
    'cannot': 'can',
    'these': 'this',
    'those': 'that',
    'himself': 'myself',
  };
  static const _irregular = {
    'saw': 'see', 'seen': 'see', 'took': 'take', 'taken': 'take', 'gave': 'give', 'given': 'give', 'got': 'get',
    'gotten': 'get', 'made': 'make', 'knew': 'know', 'known': 'know', 'said': 'say', 'told': 'tell',
    'thought': 'think', 'bought': 'buy', 'found': 'find', 'felt': 'feel', 'wrote': 'write', 'written': 'write',
    'ran': 'run', 'drank': 'drink', 'drunk': 'drink', 'ate': 'eat', 'came': 'come', 'went': 'go', 'gone': 'go',
    'did': 'do', 'done': 'do', 'had': 'have', 'brought': 'bring', 'taught': 'teach', 'sat': 'sit', 'stood': 'stand',
    'met': 'meet', 'heard': 'hear', 'kept': 'keep', 'lost': 'lose', 'paid': 'pay', 'slept': 'sleep',
    'spoke': 'speak', 'spoken': 'speak', 'woke': 'wake', 'forgot': 'forget', 'began': 'begin', 'fell': 'fall',
  };
  // Irregular simple-past forms (participle-only forms such as "seen" are not listed).
  static const _irregularPast = {
    'saw', 'took', 'gave', 'got', 'made', 'knew', 'said', 'told', 'thought', 'bought', 'found', 'felt', 'wrote',
    'ran', 'drank', 'ate', 'came', 'went', 'did', 'brought', 'taught', 'sat', 'stood', 'met', 'heard', 'kept',
    'lost', 'paid', 'slept', 'spoke', 'woke', 'forgot', 'began', 'fell',
  };
  static const _modalWords = {'will', 'would', 'shall', 'could', 'might', 'may', 'can', 'must', 'should'};
  static const _comparatives = {'better': 'good', 'best': 'good', 'worse': 'bad', 'worst': 'bad', 'more': 'much'};

  // time expressions
  static const _timeWords = {'yesterday', 'today', 'tomorrow', 'tonight', 'now', 'recently'};
  static const _timeModifiers = {'last', 'next', 'this', 'every'};
  static const _timeUnits = {
    'week', 'weeks', 'year', 'years', 'month', 'months', 'day', 'days', 'night', 'morning', 'afternoon', 'evening',
    'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday', 'weekend',
  };
  static const _pastTimeWords = {'yesterday', 'ago', 'last', 'earlier', 'before', 'recently', 'once'};
  static const _futureTimeWords = {'tomorrow', 'tonight', 'next', 'later', 'soon'};
  static const _digits = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine'];

  // clause structure
  static const _frontedSubordinators = {
    'if', 'when', 'whenever', 'while', 'before', 'after', 'until', 'since', 'once', 'unless',
  };
  static const _concessive = {'although', 'though'};

  /// [markPast] adds the earlier-time sign to a simple-past sentence that has no time word. Live signing glosses a
  /// sentence in pieces and turns it on for the first piece only, so the sign is not repeated.
  List<GlossSentence> gloss(String text, {bool markPast = true}) {
    final result = <GlossSentence>[];
    for (final (toks, terminal) in _split(text)) {
      final s = _glossSentence(toks, terminal, markPast: markPast);
      if (s.items.isNotEmpty) result.add(s);
    }
    return result;
  }

  /// Flat list of lexicon keys, fingerspelling (`#a`, `#b`...) every word without a sign.
  List<String> toSigns(List<GlossSentence> sentences, {bool Function(String)? has}) {
    final exists = has ?? vocabulary.contains;
    return [
      for (final s in sentences)
        for (final i in s.items)
          if (exists(i.gloss)) i.gloss else ..._fingerspell(i.gloss),
    ];
  }

  Iterable<String> _fingerspell(String word) sync* {
    for (final r in word.runes) {
      final c = String.fromCharCode(r);
      if (RegExp(r'[a-z]').hasMatch(c)) yield '#$c';
    }
  }

  // ---------------------------------------------------------------- tokenising

  static final _token = RegExp(r"[A-Za-z]+(?:'[A-Za-z]+)*|\d+(?:[.,]\d+)*|[.!?]|,");
  static const _copulaHosts = {'it', 'he', 'she', 'that', 'there', 'here', 'what', 'who', 'where', 'how', 'when', 'why'};

  List<(List<_Tok>, String)> _split(String text) {
    final raw = _token.allMatches(text.replaceAll('’', "'")).map((m) => m[0]!).toList();
    final out = <(List<_Tok>, String)>[];
    var current = <_Tok>[];
    for (final t in _expand(raw)) {
      if (t.lower == '.' || t.lower == '!' || t.lower == '?') {
        if (current.isNotEmpty) out.add((current, t.lower));
        current = [];
      } else {
        current.add(t);
      }
    }
    if (current.isNotEmpty) out.add((current, ''));
    return out;
  }

  List<_Tok> _expand(List<String> tokens) {
    final out = <_Tok>[];
    for (final t in tokens) {
      final l = t.toLowerCase();
      switch (l) {
        case "can't":
          out.addAll([_Tok(t.substring(0, 2)), _Tok('not')]);
        case "won't":
          out.addAll([_Tok('will'), _Tok('not')]);
        case "let's":
          out.add(_Tok('we'));
        case "ain't":
          out.addAll([_Tok('am'), _Tok('not')]);
        case "i'm":
          out.addAll([_Tok('I'), _Tok('am')]);
        default:
          if (l.endsWith("n't")) {
            out.addAll([_Tok(t.substring(0, t.length - 3)), _Tok('not')]);
          } else if (l.endsWith("'re")) {
            out.addAll([_Tok(t.substring(0, t.length - 3)), _Tok('are')]);
          } else if (l.endsWith("'ve")) {
            out.addAll([_Tok(t.substring(0, t.length - 3)), _Tok('have')]);
          } else if (l.endsWith("'ll")) {
            out.addAll([_Tok(t.substring(0, t.length - 3)), _Tok('will')]);
          } else if (l.endsWith("'d")) {
            out.addAll([_Tok(t.substring(0, t.length - 2)), _Tok('would')]);
          } else if (l.endsWith("'s")) {
            final base = t.substring(0, t.length - 2);
            out.add(_Tok(base));
            if (_copulaHosts.contains(base.toLowerCase())) out.add(_Tok('is'));
          } else {
            out.add(_Tok(t));
          }
      }
    }
    return out;
  }

  static const _units = {
    'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9,
    'ten': 10, 'eleven': 11, 'twelve': 12, 'thirteen': 13, 'fourteen': 14, 'fifteen': 15, 'sixteen': 16,
    'seventeen': 17, 'eighteen': 18, 'nineteen': 19,
  };
  static const _tens = {
    'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50, 'sixty': 60, 'seventy': 70, 'eighty': 80, 'ninety': 90,
  };

  /// "twenty five" -> "25"; numbers above ten are then signed digit by digit, like ASL does.
  List<_Tok> _spokenNumbersToDigits(List<_Tok> words) {
    bool isNumber(_Tok t) =>
        _units.containsKey(t.lower) || _tens.containsKey(t.lower) || t.lower == 'hundred' || t.lower == 'thousand';
    final out = <_Tok>[];
    var i = 0;
    while (i < words.length) {
      if (!isNumber(words[i])) {
        out.add(words[i++]);
        continue;
      }
      var j = i, total = 0, current = 0;
      while (j < words.length && isNumber(words[j])) {
        final w = words[j].lower;
        if (w == 'hundred') {
          current = (current == 0 ? 1 : current) * 100;
        } else if (w == 'thousand') {
          total += (current == 0 ? 1 : current) * 1000;
          current = 0;
        } else {
          current += _units[w] ?? _tens[w]!;
        }
        j++;
      }
      final value = total + current;
      out.add(j - i == 1 && value <= 10 ? words[i] : _Tok('$value'));
      i = j;
    }
    return out;
  }

  /// 0-10 are signed as words, larger numbers digit by digit (as ASL does for 20, 25, 300...).
  List<_Tok> _numberTokens(_Tok t) {
    final digits = t.text.replaceAll(RegExp(r'[^0-9]'), '');
    final n = int.parse(digits);
    final words = n <= 10 && !t.text.contains(RegExp(r'[.,]'))
        ? [n == 10 ? 'ten' : _digits[n]]
        : [for (final c in digits.split('')) _digits[int.parse(c)]];
    return [for (final w in words) _Tok(w)..tag = 'CD'];
  }

  // ---------------------------------------------------------------- sentence

  GlossSentence _glossSentence(List<_Tok> raw, String terminal, {bool markPast = true}) {
    var toks = _spokenNumbersToDigits(raw);
    final tags = _tagger.tag([for (final t in toks) t.text, if (terminal.isNotEmpty) terminal]);
    for (var i = 0; i < toks.length; i++) {
      toks[i].tag = tags[i];
    }
    toks = [
      for (final t in toks)
        if (RegExp(r'^\d').hasMatch(t.text)) ..._numberTokens(t) else t,
    ];
    final lowers = [for (final t in toks) t.lower];
    toks = _mergePhrases(toks);

    final question = terminal == '?';
    final pastTime = lowers.any(_pastTimeWords.contains);
    final futureTime = lowers.any(_futureTimeWords.contains);

    final segments = _reorder(_segment(toks, question));
    var pastVerb = false;
    final items = <GlossItem>[];
    var whQuestion = false;
    for (final seg in segments) {
      final clause = _processClause(seg.toks, question: question, futureTime: futureTime, pastTime: pastTime);
      pastVerb = pastVerb || clause.pastVerb;
      whQuestion = whQuestion || clause.wh;
      items.addAll(clause.items);
    }
    // Simple past without any time word: mark it with an explicit earlier-time sign.
    if (markPast && pastVerb && !question && !pastTime && !futureTime && vocabulary.contains('before') && items.isNotEmpty) {
      items.insert(0, const GlossItem('', 'before'));
    }

    final negated = toks.any((t) => _negators.contains(t.lower));
    final type = !question
        ? SentenceType.statement
        : (whQuestion ? SentenceType.whQuestion : SentenceType.yesNoQuestion);
    return GlossSentence(items, type, negated: negated);
  }

  List<_Tok> _mergePhrases(List<_Tok> toks) {
    final out = <_Tok>[];
    var i = 0;
    while (i < toks.length) {
      var merged = false;
      for (var n = 4; n >= 2 && !merged; n--) {
        if (i + n > toks.length) continue;
        final span = toks.sublist(i, i + n);
        if (span.any((t) => t.tag == ',')) continue;
        final phrase = span.map((t) => t.lower).join(' ');
        if (vocabulary.contains(phrase)) {
          out.add(_Tok(phrase)..tag = 'PHR');
          i += n;
          merged = true;
        }
      }
      if (!merged) out.add(toks[i++]);
    }
    return out;
  }

  // ---------------------------------------------------------------- clauses

  bool _clauseFollows(List<_Tok> toks, int from) {
    if (from >= toks.length) return false;
    const starts = {'PRP', 'NNP', 'NN', 'NNS', 'NNPS', 'DT', 'EX', 'PRP\$', 'CD', 'JJ', 'WP', 'WDT'};
    if (!starts.contains(toks[from].tag)) return false;
    for (var j = from; j < toks.length; j++) {
      if (toks[j].tag == ',') return false;
      if (toks[j].isVerb || toks[j].tag == 'MD') return true;
    }
    return false;
  }

  /// "My brother, who lives in Mumbai, called me": drop both commas so the clause stays inside the main one.
  List<_Tok> _inlineRelativeClauses(List<_Tok> toks, bool question) {
    if (question) return toks;
    final remove = <int>{};
    for (var i = 0; i + 1 < toks.length; i++) {
      if (toks[i].tag == ',' && const {'who', 'which', 'whom'}.contains(toks[i + 1].lower) && i > 0 && toks[i - 1].isNoun) {
        remove.add(i);
        final close = toks.indexWhere((t) => t.tag == ',', i + 1);
        if (close > 0) remove.add(close);
      }
    }
    return [for (var i = 0; i < toks.length; i++) if (!remove.contains(i)) toks[i]];
  }

  List<_Segment> _segment(List<_Tok> input, bool question) {
    final toks = _inlineRelativeClauses(input, question);
    final segs = <_Segment>[];
    var start = 0;

    void push(int end) {
      final part = toks.sublist(start, end).where((t) => t.tag != ',').toList();
      if (part.isNotEmpty) segs.add(_Segment(part, _kind(part, question, atSentenceStart: segs.isEmpty)));
    }

    for (var i = 0; i < toks.length; i++) {
      final t = toks[i];
      if (t.tag == ',') {
        push(i);
        start = i + 1;
      } else if (i > start) {
        final subordinator = _frontedSubordinators.contains(t.lower) || _concessive.contains(t.lower) || t.lower == 'because';
        final notWh = !(question && t.lower == 'when' && i == start);
        if (subordinator && notWh && _clauseFollows(toks, i + 1)) {
          push(i);
          start = i;
        } else if (t.tag == 'CC' &&
            const {'and', 'but', 'or'}.contains(t.lower) &&
            toks.sublist(start, i).any((x) => x.isVerb || x.tag == 'MD') &&
            _clauseFollows(toks, i + 1)) {
          push(i);
          start = i;
        }
      }
    }
    push(toks.length);
    return segs;
  }

  String _kind(List<_Tok> seg, bool question, {required bool atSentenceStart}) {
    final first = seg.first;
    final hasClause = seg.length > 2 && _clauseFollows(seg, 1);
    if (first.tag == 'CC' && const {'and', 'but', 'or'}.contains(first.lower)) return 'coord';
    if (!hasClause) return 'main';
    if (_concessive.contains(first.lower)) return 'concessive';
    if (first.lower == 'because') return 'because';
    if (_frontedSubordinators.contains(first.lower) && !(question && first.lower == 'when' && atSentenceStart)) {
      return 'fronted';
    }
    return 'main';
  }

  /// If/when/although clauses come before the main clause in ASL.
  List<_Segment> _reorder(List<_Segment> segs) {
    final fronted = [for (final s in segs) if (s.kind == 'fronted' || s.kind == 'concessive') s];
    if (fronted.isEmpty) return segs;
    final rest = [for (final s in segs) if (s.kind != 'fronted' && s.kind != 'concessive') s];
    for (final s in fronted) {
      if (s.kind == 'concessive') {
        s.toks.removeAt(0); // although/though
        if (rest.isNotEmpty) rest.first.toks.insert(0, _Tok('but')..tag = 'CC');
      } else if (s.toks.first.lower == 'unless') {
        s.toks
          ..removeAt(0)
          ..insertAll(0, [_Tok('if')..tag = 'IN', _Tok('not')..tag = 'RB']);
      }
    }
    return [...fronted, ...rest];
  }

  // ---------------------------------------------------------------- one clause

  /// "The food was cooked by my grandmother" -> grandmother cooked food (ASL signs agent, verb, patient).
  List<_Tok> _activize(List<_Tok> toks) {
    for (var i = 1; i + 1 < toks.length; i++) {
      if (!const {'was', 'were', 'is', 'are', 'been', 'be'}.contains(toks[i].lower) || toks[i + 1].tag != 'VBN') continue;
      final by = toks.indexWhere((t) => t.lower == 'by', i + 2);
      if (by < 0 || by + 1 >= toks.length) return toks;
      final subject = toks.sublist(0, i);
      final agent = toks.sublist(by + 1);
      if (subject.any((t) => t.isVerb || t.tag == 'MD') || agent.any((t) => t.isVerb)) return toks;
      return [...agent, toks[i + 1], ...subject, ...toks.sublist(i + 2, by)];
    }
    return toks;
  }

  ({List<GlossItem> items, bool pastVerb, bool wh}) _processClause(
    List<_Tok> input, {
    required bool question,
    required bool futureTime,
    required bool pastTime,
  }) {
    final toks = _activize(input);
    final kept = <_Tok>[];
    var pastVerb = false;
    _Tok? pendingFinish;
    var perfect = false;

    _Tok? nextNonAdverb(int k) {
      for (var j = k + 1; j < toks.length; j++) {
        if (toks[j].tag != 'RB') return toks[j];
      }
      return null;
    }

    for (var k = 0; k < toks.length; k++) {
      final t = toks[k];
      final lw = t.lower;
      final prev = k > 0 ? toks[k - 1] : null;
      final next = k + 1 < toks.length ? toks[k + 1] : null;
      final clauseStart = k == 0 || (k == 1 && toks[0].tag == 'CC');

      if (lw.isEmpty) continue; // consumed by "going to"
      if (t.tag == 'PHR') {
        kept.add(t);
        continue;
      }
      if (_articles.contains(lw)) continue;
      if (t.tag == 'EX' && ((next != null && (_copula.contains(next.lower) || next.tag == 'MD')) || (prev != null && _copula.contains(prev.lower)))) {
        continue;
      }
      if (_copula.contains(lw)) continue;
      if (_doAux.contains(lw)) {
        final follower = nextNonAdverb(k);
        final inQuestion = question && k < toks.length - 1;
        if ((follower != null && (follower.tag == 'VB' || follower.tag == 'VBP')) || next?.lower == 'not' || inQuestion) {
          continue;
        }
      }
      if (_perfectAux.contains(lw)) {
        // have/has/had + past participle (possibly across the subject in a question) is perfect aspect.
        final window = toks.skip(k + 1).take(3).toList();
        final participle = window.where((x) => x.tag == 'VBN' || x.lower == 'been').firstOrNull;
        if (participle != null) {
          if (participle.lower != 'been') perfect = true;
          continue;
        }
      }
      if (lw == 'going' && next?.lower == 'to' && k + 2 < toks.length && toks[k + 2].tag == 'VB') {
        t.gloss = 'will';
        toks[k + 1].lower = '';
        kept.add(t);
        continue;
      }
      if (lw == 'would' && next?.lower == 'like') {
        next!.gloss = 'want';
        continue;
      }
      if (t.tag == 'MD' || _modalWords.contains(lw)) {
        final sign = _modalSign[lw];
        if ((lw == 'will' || sign == 'will') && futureTime) continue;
        if (sign != null) t.gloss = sign;
        kept.add(t);
        continue;
      }
      if (t.tag == 'TO') {
        if (next != null && (next.tag == 'VB' || _objectPronouns.contains(next.lower))) continue;
        if (prev != null && _toAfterAdjective.contains(prev.lower)) continue;
        kept.add(t);
        continue;
      }
      if (lw == 'that' && (t.tag == 'IN' || t.tag == 'WDT') && !(prev == null)) continue;
      if ((lw == 'who' || lw == 'which' || lw == 'whom' || lw == 'that') &&
          prev != null &&
          prev.isNoun &&
          !(question && clauseStart)) {
        continue;
      }
      if (lw == 'than' || lw == 'of') continue;
      if (t.tag == 'JJR' || t.tag == 'RBR') {
        t.gloss ??= _comparativeBase(lw);
        if (!vocabulary.contains(lw) && t.gloss != lw) t.after.add('more');
      } else if (t.tag == 'JJS' || t.tag == 'RBS') {
        t.gloss ??= _comparativeBase(lw);
        if (!vocabulary.contains(lw) && t.gloss != lw) t.after.add('most');
      }
      if (t.tag == 'VBD' && (lw.endsWith('ed') || _irregularPast.contains(lw))) pastVerb = true;
      if (perfect && t.tag == 'VBN' && pendingFinish == null) {
        pendingFinish = t;
        if (!toks.any((x) => x.lower == 'for' || x.lower == 'since' || _negators.contains(x.lower))) t.after.add('finish');
      }
      kept.add(t);
    }

    final whClause = question && kept.isNotEmpty && const {'WRB', 'WP', 'WDT', 'WP\$'}.contains(kept.first.tag);
    var order = _timeFirst(kept);
    if (whClause) order = _whFinal(order);

    final items = <GlossItem>[];
    for (final t in order) {
      final g = _resolve(t);
      if (g == null) continue;
      items.add(g);
      for (final extra in t.after) {
        items.add(GlossItem(t.text, extra));
      }
    }
    return (items: items, pastVerb: pastVerb, wh: whClause);
  }

  String _comparativeBase(String w) {
    final irregular = _comparatives[w];
    if (irregular != null) return irregular;
    if (w.endsWith('ier') || w.endsWith('iest')) return '${w.substring(0, w.length - (w.endsWith('ier') ? 3 : 4))}y';
    for (final suffix in ['er', 'est']) {
      if (w.endsWith(suffix) && w.length > suffix.length + 2) {
        var base = w.substring(0, w.length - suffix.length);
        if (vocabulary.contains(base)) return base;
        if (base.length > 2 && base[base.length - 1] == base[base.length - 2]) base = base.substring(0, base.length - 1);
        if (vocabulary.contains(base)) return base;
        if (vocabulary.contains('${base}e')) return '${base}e';
      }
    }
    return w;
  }

  List<_Tok> _timeFirst(List<_Tok> items) {
    final front = <_Tok>[];
    final rest = <_Tok>[];
    for (var k = 0; k < items.length; k++) {
      final w = items[k].lower;
      if (_timeWords.contains(w)) {
        front.add(items[k]);
      } else if (_timeModifiers.contains(w) && k + 1 < items.length && _timeUnits.contains(items[k + 1].lower)) {
        final phrase = '$w ${items[k + 1].lower}';
        front.add(vocabulary.contains(phrase) ? (_Tok(phrase)..tag = 'PHR') : items[k]);
        if (!vocabulary.contains(phrase)) front.add(items[k + 1]);
        k++;
      } else if (w == 'ago' && rest.isNotEmpty) {
        // "two days ago": pull the quantity and unit forward with "ago".
        final unit = rest.removeLast();
        final quantity = rest.isNotEmpty && _digits.contains(rest.last.lower) ? [rest.removeLast()] : <_Tok>[];
        front.addAll([...quantity, unit, items[k]]);
      } else {
        rest.add(items[k]);
      }
    }
    return [...front, ...rest];
  }

  /// WH-words go last in ASL. "how you" stays put, as in the conventional greeting.
  List<_Tok> _whFinal(List<_Tok> items) {
    final at = items.indexWhere((t) => _wh.contains(t.lower));
    if (at < 0 || items.length == 1) return items;
    final rest = [...items.sublist(0, at), ...items.sublist(at + 1)];
    if (items[at].lower == 'how' && rest.length == 1 && const {'you', 'your'}.contains(rest.first.lower)) return items;
    final length = at + 1 < items.length && items[at].lower == 'how' && const {'many', 'much', 'old', 'long'}.contains(items[at + 1].lower)
        ? 2
        : 1;
    return [...items.sublist(0, at), ...items.sublist(at + length), ...items.sublist(at, at + length)];
  }

  // ---------------------------------------------------------------- lookup

  /// Picks the lexicon key: explicit override, exact form, alias, lemma, regular inflection, else the word itself.
  GlossItem? _resolve(_Tok t) {
    final w = t.lower;
    if (t.gloss != null) return GlossItem(t.text, t.gloss!);
    final irregular = _irregular[w];
    if (irregular != null && vocabulary.contains(irregular)) return GlossItem(t.text, irregular);
    if (vocabulary.contains(w)) return GlossItem(t.text, w);
    final alias = _alias[w];
    if (alias != null && vocabulary.contains(alias)) return GlossItem(t.text, alias);
    final lemma = _lemmas[w] ?? _stripSuffix(w);
    if (lemma != null && vocabulary.contains(lemma)) return GlossItem(t.text, lemma);
    if (_skip.contains(w)) return null;
    return GlossItem(t.text, w);
  }

  String? _stripSuffix(String w) {
    if (w.length < 4) return null;
    final candidates = <String>[
      if (w.endsWith('ies')) '${w.substring(0, w.length - 3)}y',
      if (w.endsWith('es')) w.substring(0, w.length - 2),
      if (w.endsWith('s')) w.substring(0, w.length - 1),
      if (w.endsWith('ing')) ...[w.substring(0, w.length - 3), '${w.substring(0, w.length - 3)}e'],
      if (w.endsWith('ed')) ...[w.substring(0, w.length - 2), w.substring(0, w.length - 1)],
    ];
    for (final c in candidates) {
      if (vocabulary.contains(c)) return c;
    }
    return null;
  }
}
