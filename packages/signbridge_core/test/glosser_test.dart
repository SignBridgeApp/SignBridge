import 'dart:io';

import 'package:signbridge_core/signbridge_core.dart';
import 'package:test/test.dart';

// Expected glosses are hand-written ASL word order over the 2,000-word WLASL lexicon.
// Each row: sentence | expected glosses (space separated, multiword phrases joined by '_') | sentence type
const golden = <(String, String, SentenceType)>[
  ('Hello', 'hello', SentenceType.statement),
  ('Hi there', 'hello there', SentenceType.statement),
  ('Thank you', 'thank_you', SentenceType.statement),
  ('Thanks!', 'thank_you', SentenceType.statement),
  ('How are you?', 'how you', SentenceType.whQuestion),
  ('What is your name?', 'your name what', SentenceType.whQuestion),
  ('My name is John', 'my name john', SentenceType.statement),
  ('Where is the bathroom?', 'bathroom where', SentenceType.whQuestion),
  ('Who is she?', 'she who', SentenceType.whQuestion),
  ('Why are you sad?', 'you sad why', SentenceType.whQuestion),
  ('When do you eat?', 'you eat when', SentenceType.whQuestion),
  ('How many books do you have?', 'book you have how many', SentenceType.whQuestion),
  ('Do you like ice cream?', 'you like ice_cream', SentenceType.yesNoQuestion),
  ('Do you want water?', 'you want water', SentenceType.yesNoQuestion),
  ('Can you help me?', 'can you help me', SentenceType.yesNoQuestion),
  ('Are you happy?', 'you happy', SentenceType.yesNoQuestion),
  ('Is she a teacher?', 'she teacher', SentenceType.yesNoQuestion),
  ('I am happy', 'i happy', SentenceType.statement),
  ('I am not happy', 'i not happy', SentenceType.statement),
  ("I don't know", 'i not know', SentenceType.statement),
  ("I can't go", 'i can not go', SentenceType.statement),
  ("He doesn't like milk", 'she not like milk', SentenceType.statement),
  ("I don't want to go to school tomorrow", 'tomorrow i not want go to school', SentenceType.statement),
  ('I want to drink water', 'i want drink water', SentenceType.statement),
  ('I need to eat', 'i need eat', SentenceType.statement),
  ('The book is on the table', 'book on table', SentenceType.statement),
  ('I love my mother', 'i love my mother', SentenceType.statement),
  ('Mom is at home', 'mom home', SentenceType.statement),
  ('I went to school yesterday', 'yesterday i go to school', SentenceType.statement),
  ('Tomorrow I will work', 'tomorrow i will work', SentenceType.statement),
  ('I will see you tonight', 'tonight i will see you', SentenceType.statement),
  ('I saw him two days ago', 'two day ago i see she', SentenceType.statement),
  ('If it rains, I will stay home', 'if rain i will stay home', SentenceType.statement),
  ('I will stay home if it rains', 'if rain i will stay home', SentenceType.statement),
  ('I have 25 books', 'i have two five book', SentenceType.statement),
  ('I have 3 friends', 'i have three friend', SentenceType.statement),
  ("Let's go", 'we go', SentenceType.statement),
  ("They're eating", 'they eat', SentenceType.statement),
  ("It's cold today", 'today cold', SentenceType.statement),
  ('I am learning sign language', 'i learn sign_language', SentenceType.statement),
];

void main() {
  final dir = Directory('../../app/assets');
  final lexicon = Lexicon(
    File('${dir.path}/lexicon/lexicon.bin').readAsBytesSync(),
    File('${dir.path}/lexicon/lexicon.json').readAsStringSync(),
  );
  final glosser = AslGlosser.fromJson(lexicon.words, File('${dir.path}/lemmas.json').readAsStringSync());

  String run(String text) => [
        for (final s in glosser.gloss(text)) s.glosses.map((g) => g.replaceAll(' ', '_')).join(' '),
      ].join(' | ');

  var exact = 0;
  for (final (sentence, expected, type) in golden) {
    test(sentence, () {
      final got = run(sentence);
      if (got == expected) exact++;
      expect(got, expected);
      expect(glosser.gloss(sentence).first.type, type);
    });
  }

  test('exact sentence match rate', () {
    // ignore: avoid_print
    print('exact: $exact / ${golden.length}');
  });

  test('unknown words are fingerspelled', () {
    final signs = glosser.toSigns(glosser.gloss('Bipin'), has: lexicon.contains);
    expect(signs, ['#b', '#i', '#p', '#i', '#n']);
  });

  test('every sign produced exists in the lexicon', () {
    for (final (sentence, _, _) in golden) {
      for (final s in glosser.toSigns(glosser.gloss(sentence), has: lexicon.contains)) {
        expect(lexicon.contains(s), isTrue, reason: '$sentence -> $s');
      }
    }
  });
}
