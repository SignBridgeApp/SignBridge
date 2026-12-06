import 'dart:convert';

enum SentenceType { statement, yesNoQuestion, whQuestion }

class GlossItem {
  const GlossItem(this.word, this.gloss);

  /// Surface text as spoken (lowercase).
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

/// Rule based English to ASL gloss converter. No parser and no model: a lemma table, function-word rules and a
/// few conservative ASL ordering rules (WH-final, time-first, if-first), in the spirit of upstream
/// spoken-to-signed `text_to_gloss/rules.py` and `asl.py`.
class AslGlosser {
  AslGlosser(this.vocabulary, Map<String, String> lemmas) : _lemmas = lemmas;

  factory AslGlosser.fromJson(Iterable<String> vocabulary, String lemmaJson) => AslGlosser(
        vocabulary.where((w) => !w.startsWith('#')).toSet(),
        Map<String, String>.from(jsonDecode(lemmaJson) as Map),
      );

  /// Lowercase lexicon words, including multiword phrases such as "thank you".
  final Set<String> vocabulary;
  final Map<String, String> _lemmas;

  static const _wh = {'what', 'who', 'whom', 'where', 'when', 'why', 'how', 'which', 'whose'};
  static const _articles = {'a', 'an', 'the'};
  static const _copula = {'am', 'is', 'are', 'be', 'been', 'being', 'was', 'were'};
  static const _doAux = {'do', 'does', 'did'};
  static const _aux = {'would', 'could', 'might', 'shall', 'may', 'must', 'has', 'had', 'having'};
  static const _skip = {
    'of', 'at', 'just', 'very', 'really', 'also', 'so', 'than', 'then', 'as', 'by', 'about', 'it', 'its', 'some',
    'any', 'too', 'quite', 'rather', 'let', 'oh', 'um', 'uh', 'well', 'actually', 'still', 'yet',
  };
  static const _toVerbBefore = {
    'want', 'wants', 'wanted', 'need', 'needs', 'needed', 'like', 'likes', 'love', 'loves', 'try', 'tries', 'tried',
    'hope', 'wish', 'plan', 'decide', 'start', 'begin', 'going', 'have', 'has', 'had', 'able', 'used', 'how', 'what',
    'forget', 'remember', 'learn', 'ready',
  };
  static const _toAfterAdjective = {
    'nice', 'glad', 'happy', 'pleased', 'ready', 'easy', 'hard', 'difficult', 'afraid', 'scared', 'excited', 'sad',
    'proud', 'free', 'sorry', 'lucky', 'eager', 'willing',
  };
  static const _objectPronouns = {'me', 'you', 'him', 'her', 'us', 'them'};
  static const _negators = {'not', 'never', 'nobody', 'nothing', 'none', 'nowhere', 'neither'};
  static const _alias = {
    'he': 'she',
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
    'him': 'she',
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
  static const _timeWords = {'yesterday', 'today', 'tomorrow', 'tonight', 'now', 'recently'};
  static const _timeModifiers = {'last', 'next', 'this', 'every'};
  static const _timeUnits = {
    'week', 'weeks', 'year', 'years', 'month', 'months', 'day', 'days', 'night', 'morning', 'afternoon', 'evening',
    'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday', 'weekend',
  };
  static const _digits = ['zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine'];

  List<GlossSentence> gloss(String text) {
    final result = <GlossSentence>[];
    for (final (tokens, terminal) in _splitSentences(text)) {
      final s = _glossSentence(tokens, terminal);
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

  static final _token = RegExp(r"[a-z]+(?:'[a-z]+)*|\d+(?:[.,]\d+)*|[.!?]|,");

  List<(List<String>, String)> _splitSentences(String text) {
    final raw = _token.allMatches(text.toLowerCase().replaceAll('’', "'")).map((m) => m[0]!).toList();
    final out = <(List<String>, String)>[];
    var current = <String>[];
    for (final t in _expand(raw)) {
      if (t == '.' || t == '!' || t == '?') {
        if (current.isNotEmpty) out.add((current, t));
        current = [];
      } else {
        current.add(t);
      }
    }
    if (current.isNotEmpty) out.add((current, ''));
    return out;
  }

  static const _copulaHosts = {'it', 'he', 'she', 'that', 'there', 'here', 'what', 'who', 'where', 'how', 'when', 'why'};

  List<String> _expand(List<String> tokens) {
    final out = <String>[];
    for (final t in tokens) {
      switch (t) {
        case "can't":
          out.addAll(['can', 'not']);
        case "won't":
          out.addAll(['will', 'not']);
        case "let's":
          out.add('we');
        case "ain't":
          out.addAll(['am', 'not']);
        case "i'm":
          out.addAll(['i', 'am']);
        default:
          if (t.endsWith("n't")) {
            out.addAll([t.substring(0, t.length - 3), 'not']);
          } else if (t.endsWith("'re")) {
            out.addAll([t.substring(0, t.length - 3), 'are']);
          } else if (t.endsWith("'ve")) {
            out.addAll([t.substring(0, t.length - 3), 'have']);
          } else if (t.endsWith("'ll")) {
            out.addAll([t.substring(0, t.length - 3), 'will']);
          } else if (t.endsWith("'d")) {
            out.addAll([t.substring(0, t.length - 2), 'would']);
          } else if (t.endsWith("'s")) {
            final base = t.substring(0, t.length - 2);
            out.add(base);
            if (_copulaHosts.contains(base)) out.add('is');
          } else {
            out.add(t);
          }
      }
    }
    return out;
  }

  /// 0-10 are signed as words, larger numbers digit by digit (as ASL does for 20, 25, 300...).
  List<String> _numberWords(String number) {
    final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return const [];
    final n = int.parse(digits);
    if (n <= 10 && !number.contains(RegExp(r'[.,]'))) return [n == 10 ? 'ten' : _digits[n]];
    return [for (final c in digits.split('')) _digits[int.parse(c)]];
  }

  static const _units = {
    'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9,
    'ten': 10, 'eleven': 11, 'twelve': 12, 'thirteen': 13, 'fourteen': 14, 'fifteen': 15, 'sixteen': 16,
    'seventeen': 17, 'eighteen': 18, 'nineteen': 19,
  };
  static const _tens = {
    'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50, 'sixty': 60, 'seventy': 70, 'eighty': 80, 'ninety': 90,
  };

  /// "twenty five" -> "25", so numbers above ten are signed digit by digit like ASL does. Runs of plain
  /// small number words ("one", "two" apart) stay as they are.
  List<String> _spokenNumbersToDigits(List<String> words) {
    bool isNumber(String w) => _units.containsKey(w) || _tens.containsKey(w) || w == 'hundred' || w == 'thousand';
    final out = <String>[];
    var i = 0;
    while (i < words.length) {
      if (!isNumber(words[i])) {
        out.add(words[i++]);
        continue;
      }
      var j = i, total = 0, current = 0;
      while (j < words.length && isNumber(words[j])) {
        final w = words[j];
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
      if (j - i == 1 && value <= 10) {
        out.add(words[i]);
      } else {
        out.add('$value');
      }
      i = j;
    }
    return out;
  }

  // ---------------------------------------------------------------- rules

  GlossSentence _glossSentence(List<String> words, String terminal) {
    final tokens = <String>[];
    for (final t in _spokenNumbersToDigits(words)) {
      if (RegExp(r'^\d').hasMatch(t)) {
        tokens.addAll(_numberWords(t));
      } else {
        tokens.add(t);
      }
    }

    final startsWh = [for (var i = 0; i < tokens.length; i++) if (_wh.contains(tokens[i]) && (i == 0 || tokens[i - 1] == ',')) i]
        .isNotEmpty;
    final isQuestion = terminal == '?' || (startsWh && tokens.length > 2 && _doAux.union(_copula).contains(tokens[1]));
    final type = !isQuestion
        ? SentenceType.statement
        : (startsWh ? SentenceType.whQuestion : SentenceType.yesNoQuestion);

    var items = _merge(tokens);
    final negated = items.any((i) => _negators.contains(i.word));

    items = _dropFunctionWords(items, isQuestion);
    items = _ifFirst(items);
    items = _timeFirst(items);
    if (type == SentenceType.whQuestion) items = _whFinal(items);

    final out = <GlossItem>[];
    for (final i in items) {
      if (i.word == ',') continue;
      final g = _resolve(i);
      if (g != null) out.add(g);
    }
    return GlossSentence(out, type, negated: negated);
  }

  List<GlossItem> _merge(List<String> tokens) {
    final out = <GlossItem>[];
    var i = 0;
    while (i < tokens.length) {
      var merged = false;
      for (var n = 4; n >= 2 && !merged; n--) {
        if (i + n > tokens.length) continue;
        final span = tokens.sublist(i, i + n);
        if (span.contains(',')) continue;
        final phrase = span.join(' ');
        if (vocabulary.contains(phrase)) {
          out.add(GlossItem(phrase, phrase));
          i += n;
          merged = true;
        }
      }
      if (!merged) {
        out.add(GlossItem(tokens[i], tokens[i]));
        i++;
      }
    }
    return out;
  }

  List<GlossItem> _dropFunctionWords(List<GlossItem> items, bool question) {
    final out = <GlossItem>[];
    for (var k = 0; k < items.length; k++) {
      final w = items[k].word;
      final next = k + 1 < items.length ? items[k + 1].word : '';
      final prev = k > 0 ? items[k - 1].word : '';
      if (_articles.contains(w) || _copula.contains(w)) continue;
      // "do you like it?" / "I do not like it": the auxiliary carries no sign. Emphatic "I do like it" keeps it.
      if (_doAux.contains(w) && (question || next == 'not' || next == 'never')) continue;
      // Perfect aspect ("have you been learning", "it's been a long day") has no sign of its own.
      if (const {'have', 'has', 'had'}.contains(w) && (next == 'been' || (next == 'you' && k + 2 < items.length && items[k + 2].word == 'been'))) {
        continue;
      }
      if (w == 'to' &&
          (_toVerbBefore.contains(prev) ||
              _toAfterAdjective.contains(prev) ||
              _copula.contains(next) ||
              _objectPronouns.contains(next))) {
        continue;
      }
      if (_aux.contains(w) && !vocabulary.contains(w)) continue;
      out.add(items[k]);
    }
    return out;
  }

  /// "I stay home if it rains" -> IF IT RAINS I STAY HOME.
  List<GlossItem> _ifFirst(List<GlossItem> items) {
    final at = items.indexWhere((i) => i.word == 'if');
    if (at <= 0) return items;
    return [
      ...items.sublist(at).where((i) => i.word != ','),
      ...items.sublist(0, at).where((i) => i.word != ','),
    ];
  }

  List<GlossItem> _timeFirst(List<GlossItem> items) {
    final front = <GlossItem>[];
    final rest = <GlossItem>[];
    for (var k = 0; k < items.length; k++) {
      final w = items[k].word;
      if (_timeWords.contains(w)) {
        front.add(items[k]);
      } else if (_timeModifiers.contains(w) && k + 1 < items.length && _timeUnits.contains(items[k + 1].word)) {
        final phrase = '$w ${items[k + 1].word}';
        if (vocabulary.contains(phrase)) {
          front.add(GlossItem(phrase, phrase));
        } else {
          front.addAll([items[k], items[k + 1]]);
        }
        k++;
      } else if (w == 'ago' && rest.isNotEmpty) {
        // "two days ago": pull the quantity and unit forward with "ago".
        final unit = rest.removeLast();
        final quantity = rest.isNotEmpty && _digits.contains(rest.last.word) ? [rest.removeLast()] : <GlossItem>[];
        front.addAll([...quantity, unit, items[k]]);
      } else {
        rest.add(items[k]);
      }
    }
    return [...front, ...rest];
  }

  /// WH-words go last in ASL. "how you" stays put, as in the conventional greeting.
  List<GlossItem> _whFinal(List<GlossItem> items) {
    final at = items.indexWhere((i) => _wh.contains(i.word));
    if (at < 0 || items.length == 1) return items;
    final rest = [...items.sublist(0, at), ...items.sublist(at + 1)];
    if (items[at].word == 'how' && rest.length == 1 && const {'you', 'your'}.contains(rest.first.word)) return items;
    final length = _whPhraseLength(items, at);
    return [...items.sublist(0, at), ...items.sublist(at + length), ...items.sublist(at, at + length)];
  }

  /// "how many", "how much", "how old" are one WH phrase.
  int _whPhraseLength(List<GlossItem> items, int at) {
    if (at + 1 >= items.length) return 1;
    final n = items[at + 1].word;
    return items[at].word == 'how' && const {'many', 'much', 'old', 'long'}.contains(n) ? 2 : 1;
  }

  // ---------------------------------------------------------------- lookup

  /// Picks the lexicon key: exact form, alias, lemma, regular inflection, else the word itself (fingerspelled).
  GlossItem? _resolve(GlossItem item) {
    final w = item.word;
    final irregular = _irregular[w];
    if (irregular != null && vocabulary.contains(irregular)) return GlossItem(w, irregular);
    if (vocabulary.contains(w)) return item;
    final alias = _alias[w];
    if (alias != null && vocabulary.contains(alias)) return GlossItem(w, alias);
    final lemma = _lemmas[w] ?? _stripSuffix(w);
    if (lemma != null && vocabulary.contains(lemma)) return GlossItem(w, lemma);
    if (_skip.contains(w)) return null;
    return item;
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
