// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart' show PollEventContent, RelationshipTypes;

import 'link_preview_event.dart';

/// Everybody sends the second name of each pair (MSC3381). The first one waits
/// for a version of rooms that does not exist yet.
const pollTypes = {'m.poll.start', PollEventContent.startType};
const pollEndTypes = {'m.poll.end', PollEventContent.endType};

const voteTypes = {'m.poll.response', PollEventContent.responseType};

const _hiddenKind = {'m.undisclosed', 'org.matrix.msc3381.poll.undisclosed'};
const _visibleKind = {'m.disclosed', 'org.matrix.msc3381.poll.disclosed'};

/// Plain text in a map of its own (MSC1767).
const _textType = 'org.matrix.msc1767.text';

/// Longer than any honest ID of an answer.
const _longestId = 255;

/// The poll that the [content] of an event starts. Null if there is no
/// question or nothing to choose from.
///
/// Not the SDK's reader, which fails on content that is not as expected.
PollContent? pollIn(Map<String, Object?> content) {
  final poll = content[PollEventContent.startType] ?? content['m.poll'];
  if (poll is! Map<String, Object?>) return null;
  final question = _text(poll['question']);
  final answers = poll['answers'];
  if (question.isEmpty || answers is! List) return null;
  final options = <String, PollOption>{};
  // Nobody is asked to read ten thousand that are all wrong.
  for (final answer in answers.take(10 * PollContent.mostOptions)) {
    if (options.length == PollContent.mostOptions) break;
    if (answer is! Map<String, Object?>) continue;
    final id = answer['id'] ?? answer['m.id'];
    if (id is! String || id.isEmpty || id.length > _longestId) continue;
    final text = _text(answer);
    if (text.isNotEmpty) options.putIfAbsent(id, () => PollOption(id, text));
  }
  if (options.isEmpty) return null;
  final most = poll['max_selections'];
  final kind = poll['kind'];
  return PollContent(
    question: question,
    options: [...options.values],
    maxChoices: most is num && most.isFinite && most >= 1
        ? most.clamp(1, PollContent.mostOptions).floor()
        : 1,
    // An unknown kind counts as hidden.
    results: _visibleKind.contains(kind) && !_hiddenKind.contains(kind)
        ? PollResults.visible
        : PollResults.hidden,
  );
}

/// The answers that the [content] of a vote names, in its order. Empty if it
/// takes the vote before back. What is no ID becomes one that no poll has, so
/// that it spoils the vote as in other apps.
List<String> voteIn(Map<String, Object?> content) {
  final old = content[PollEventContent.responseType];
  final chosen = old is Map<String, Object?>
      ? old['answers']
      : content['m.selections'];
  if (chosen is! List) return const [''];
  // No poll allows more, and what is too much is cut.
  return [
    for (final id in chosen.take(PollContent.mostOptions))
      id is String && id.length <= _longestId ? id : '',
  ];
}

/// What a [poll] says as an event, in the form that Element uses.
///
/// As a change of the poll [before] an answer keeps its ID as long as the
/// question and its words are the same. Every other one gets a new ID: a vote
/// that was on its way for the former words must not count for the new ones.
Map<String, Object?> pollContentFor(NewPoll poll, {PollContent? before}) {
  // Votes name the IDs, and nobody else sees them. They only have to be
  // different from each other and from those of all former versions.
  final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final known = {
    if (before != null && before.question == poll.question)
      for (final option in before.options.reversed) option.text: option.id,
  };
  final words = [
    poll.question,
    for (final (i, option) in poll.options.indexed) '${i + 1}. $option',
  ].join('\n');
  return {
    // For apps that know no polls.
    _textType: words,
    ...noPreviewsFor(words),
    PollEventContent.startType: {
      'question': {_textType: poll.question},
      'kind': switch (poll.results) {
        PollResults.visible => _visibleKind.last,
        PollResults.hidden => _hiddenKind.last,
      },
      'max_selections': poll.maxChoices,
      'answers': [
        for (final (i, option) in poll.options.indexed)
          {'id': known[option] ?? '$stamp-${i + 1}', _textType: option},
      ],
    },
  };
}

Map<String, Object?> _aboutPoll(String pollId) => {
  'm.mentions': <String, Object?>{},
  'm.relates_to': {'rel_type': RelationshipTypes.reference, 'event_id': pollId},
};

/// A vote for exactly the answers [optionIds]. Without any it takes back the
/// one before.
Map<String, Object?> voteContentFor(String pollId, List<String> optionIds) => {
  ..._aboutPoll(pollId),
  PollEventContent.responseType: {'answers': optionIds},
};

Map<String, Object?> pollEndContentFor(String pollId) => {
  ..._aboutPoll(pollId),
  PollEventContent.endType: <String, Object?>{},
  // Required, and what apps show that know no polls. It names no winner: votes
  // can be missing here.
  _textType: 'The poll has ended.',
};

/// Plain text as polls carry it (MSC1767), on one line.
String _text(Object? value) {
  if (value is! Map<String, Object?>) return '';
  final text = switch (value[_textType] ?? value['m.text']) {
    final String text => text,
    // One wording for each media type, the best one first.
    final List<Object?> forms =>
      forms.take(10).map(_plain).nonNulls.firstOrNull,
    _ => null,
  };
  return cleanName(text ?? '', longest: PollContent.longestText);
}

String? _plain(Object? form) => switch (form) {
  {'body': final String body} when _isPlain(form) => body,
  _ => null,
};

bool _isPlain(Map<Object?, Object?> form) =>
    const {null, 'text/plain'}.contains(form['mimetype']);
