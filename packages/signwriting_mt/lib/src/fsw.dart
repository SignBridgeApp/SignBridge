/// Port of `SignWritingTokenizer.tokens_to_text` (signwriting package): joins factored tokens into FSW.
String tokensToFsw(List<String> tokens) {
  var s = tokens.join(' ');
  s = s.replaceAllMapped(RegExp(r' p(\d*) p(\d*)'), (m) => '${m[1]}x${m[2]}');
  s = s.replaceAllMapped(RegExp(r' c(\d)\d? r(.)'), (m) => '${m[1]}${m[2]}');
  s = s.replaceAllMapped(RegExp(r' c(\d)\d?'), (m) => '${m[1]} 0');
  s = s.replaceAllMapped(RegExp(r' r(.)'), (m) => '0${m[1]}');
  s = s.replaceAll(' ', '');
  return s.replaceAllMapped(RegExp(r'([0-9])([MBLR])'), (m) => '${m[1]} ${m[2]}');
}

/// Joins the per-word token rows (primary + 4 factors) the way `process_translation_output` does.
String rowsToFsw(List<List<String>> rows) {
  final symbols = [for (final r in rows) r.join(' ').replaceAll('M c0 r0', 'M')];
  return tokensToFsw(symbols.join(' ').split(' '));
}
