// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'bot_profile.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'safe_pattern.dart';
import 'sign_in.dart';
import 'web_page.dart';

/// A profile that cannot be used. Holds no text of the profile except names.
final class ProfileException implements Exception {
  const ProfileException(this.path, this.problem);

  final String path;
  final String problem;

  @override
  String toString() => 'ProfileException at $path: $problem';
}

/// The longest file that is read.
const maxProfileLength = 64 * 1024;

const _maxPatterns = 240;
const _maxEntries = 100;

/// Sentences that must never pass for a success or a list, in any profile.
const _failures = [
  '',
  'x',
  'Something else.',
  'Unknown command, use the `help` command for help.',
  'Login failed: no',
  'Failed to submit input: no',
  'Error: no',
  'You already have an ongoing login. You can use `!x cancel` to cancel it.',
  'Please enter your Password',
];

final _id = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');
final _word = RegExp(r'^[!-~]{1,60}$');
final _flow = RegExp(r'^[A-Za-z0-9_-]{1,40}$');
final _paramName = RegExp(r'^[a-z]{1,20}$');
final commandGap = RegExp(r'\{([a-z]{1,20})\}');

/// Actions that the app knows how to use, and what each gap in them may be.
const _actions = {
  'help', 'version', 'flows', 'login', 'relogin', 'accounts', 'logout', //
  'cancel', 'search', 'resolveIdentifier', 'createDm', 'createGroup',
  'joinByLink', 'previewLink', 'communities', 'addCommunity',
  'removeCommunity', 'openChannel',
};

/// Reads and checks profiles. Keeps patterns, since many are shared.
final class ProfileReader {
  final _patterns = <String, SafePattern>{};

  /// The JSON object in [text]. Throws a [ProfileException].
  static Map<String, Object?> decode(String text) {
    if (text.length > maxProfileLength) {
      throw const ProfileException('', 'too long');
    }
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const ProfileException('', 'no JSON');
    }
    if (json is! Map<String, Object?>) {
      throw const ProfileException('', 'no object');
    }
    return json;
  }

  /// Reads [json], put on top of [base] if it extends that one. Throws a
  /// [ProfileException].
  BotProfile read(
    Map<String, Object?> json, {
    Map<String, Object?>? base,
    bool isAdded = false,
  }) {
    final top = _Node('', json);
    final parent = top.text('extends');
    if (parent != null && (base == null || base['id'] != parent)) {
      throw const ProfileException('extends', 'unknown profile');
    }
    if (parent != null && base!.containsKey('extends')) {
      throw const ProfileException('extends', 'extends another one itself');
    }
    return _Build(
      _Node('', parent == null ? json : _merge(base!, json)),
      _patterns,
    ).profile(isAdded: isAdded);
  }

  /// Named parts replace those of the base, lists of rules go in front, words
  /// are joined, and null takes something away.
  Map<String, Object?> _merge(
    Map<String, Object?> base,
    Map<String, Object?> own,
  ) {
    final result = {...base, ...own};
    for (final key in const ['identify', 'prefix', 'fields', 'states', 'web']) {
      result[key] = _over(base[key], own[key]);
    }
    result['reserved'] = _joined(base['reserved'], own['reserved']);
    result['replies'] = _joined(own['replies'], base['replies']);
    final actions = _over(base['actions'], own['actions']);
    if (actions is Map<String, Object?>) {
      for (final MapEntry(:key, :value) in actions.entries.toList()) {
        final old = switch (base['actions']) {
          final Map<String, Object?> all => all[key],
          _ => null,
        };
        if (value == null) {
          actions.remove(key);
        } else if (old is Map<String, Object?> &&
            value is Map<String, Object?> &&
            !identical(old, value)) {
          actions[key] = {
            ...old,
            ...value,
            'params': _over(old['params'], value['params']),
            'replies': _joined(value['replies'], old['replies']),
          }..removeWhere((_, part) => part == null);
        }
      }
    }
    result['actions'] = actions;
    return result..removeWhere((_, value) => value == null);
  }

  /// Leaves whatever is no map or list as it is, for the check that follows.
  static Object? _over(Object? base, Object? own) => switch ((base, own)) {
    (final Map<String, Object?> a, final Map<String, Object?> b) => {
      ...a,
      ...b,
    },
    (_, null) => base,
    _ => own,
  };

  static Object? _joined(Object? first, Object? second) =>
      switch ((first, second)) {
        (final List<Object?> a, final List<Object?> b) => [...a, ...b],
        (null, _) => second,
        (_, null) => first,
        // Never quietly without the part that is no list.
        (List<Object?>(), _) => second,
        _ => first,
      };
}

/// A JSON object together with where it stands. Every access says what it
/// expects, and [done] refuses what nobody asked for.
final class _Node {
  _Node(this.path, this._json);

  final String path;
  final Map<String, Object?> _json;
  final _asked = <String>{};

  Never fail(String key, String problem) =>
      throw ProfileException(path.isEmpty ? key : '$path.$key', problem);

  Iterable<String> get keys => _json.keys;

  T? _get<T extends Object>(String key, String expected) {
    _asked.add(key);
    if (!_json.containsKey(key)) return null;
    final value = _json[key];
    return value is T ? value : fail(key, 'no $expected');
  }

  String? text(String key, {int max = 200, RegExp? like}) {
    final value = _get<String>(key, 'text');
    if (value == null) return null;
    if (value.isEmpty || value.length > max) fail(key, 'empty or too long');
    if (!isVisibleLine(value)) fail(key, 'invisible character');
    if (like != null && !like.hasMatch(value)) fail(key, 'not allowed');
    return value;
  }

  bool flag(String key) => _get<bool>(key, 'true or false') ?? false;

  int? number(String key, int min, int max) {
    final value = _get<int>(key, 'whole number');
    if (value == null) return null;
    return value >= min && value <= max ? value : fail(key, 'out of range');
  }

  T? oneOf<T extends Enum>(String key, List<T> values) {
    final name = text(key);
    if (name == null) return null;
    return values.asNameMap()[name] ?? fail(key, 'unknown value');
  }

  List<Object?> list(String key) {
    final value = _get<List<Object?>>(key, 'list') ?? const [];
    if (value.length > 4 * _maxEntries) fail(key, 'too many entries');
    return value;
  }

  Set<String> words(String key, RegExp like) => {
    for (final value in list(key))
      if (value is String && like.hasMatch(value))
        value
      else
        fail(key, 'not allowed'),
  };

  _Node? node(String key) {
    final value = _get<Map<String, Object?>>(key, 'object');
    if (value == null) return null;
    if (value.length > _maxEntries) fail(key, 'too many entries');
    return _Node(path.isEmpty ? key : '$path.$key', value);
  }

  List<_Node> nodes(String key) => [
    for (final (index, value) in list(key).indexed)
      if (value is Map<String, Object?>)
        _Node('${path.isEmpty ? '' : '$path.'}$key[$index]', value)
      else
        fail('$key[$index]', 'no object'),
  ];

  /// Every entry of the object [key], by its name.
  Map<String, T> each<T>(String key, T Function(_Node node, String name) read) {
    final all = node(key);
    if (all == null) return const {};
    return {for (final name in all.keys) name: read(all, name)};
  }

  T need<T extends Object>(String key, T? value) =>
      value ?? fail(key, 'missing');

  void done() {
    for (final key in _json.keys) {
      if (!_asked.contains(key)) fail(key, 'unknown');
    }
  }
}

final class _Build {
  _Build(this._top, this._patterns);

  final _Node _top;
  final Map<String, SafePattern> _patterns;
  var _patternCount = 0;

  BotProfile profile({required bool isAdded}) {
    if (_top.number('schema', 0, 1 << 30) != 1) {
      _top.fail('schema', 'not version 1');
    }
    final id = _top.need('id', _top.text('id', like: _id));
    _top.text('extends', like: _id);
    final service = _top.node('service');
    final serviceId = service?.need('id', service.text('id', like: _id));
    final serviceName = service?.need('name', service.text('name', max: 40));
    service?.done();

    final prefix = _top.need('prefix', _top.node('prefix'));
    final word = prefix.need('default', prefix.text('default'));
    if (!isPrefix(word)) prefix.fail('default', 'not allowed');
    final prefixPattern = _pattern(prefix, 'learn', groups: {'prefix'});
    prefix.done();

    final web = _top.each('web', _web);
    _checkDomains(web);
    final actions = _top.each('actions', (all, name) {
      if (!_actions.contains(name)) all.fail(name, 'unknown');
      final node = all.need(name, all.node(name));
      return _action(node, name, web);
    });
    final result = BotProfile(
      id: id,
      service: serviceId == null ? null : ServiceId(serviceId),
      serviceName: serviceName,
      signs: _signs(serviceName),
      prefix: word,
      prefixPattern: prefixPattern,
      reserved: {
        for (final word in _top.words('reserved', _word)) word.toLowerCase(),
      },
      logins: _logins(web),
      actions: actions,
      replies: _rules(_top),
      fields: _top.each(
        'fields',
        (all, name) => all.need(name, all.oneOf(name, FieldKind.values)),
      ),
      states: _top.each(
        'states',
        (all, name) => all.need(name, all.oneOf(name, LoginState.values)),
      ),
      web: web,
      risk: _top.oneOf('risk', RiskLevel.values) ?? RiskLevel.normal,
      isAdded: isAdded,
    );
    _top.done();
    return result;
  }

  SafePattern? _pattern(
    _Node node,
    String key, {
    Set<String> groups = const {},
    Set<String> also = const {},
  }) {
    final source = node.text(key, max: SafePattern.maxLength);
    if (source == null) return null;
    if (++_patternCount > _maxPatterns) node.fail(key, 'too many patterns');
    final SafePattern pattern;
    try {
      pattern = _patterns[source] ??= SafePattern(source);
    } on FormatException {
      node.fail(key, 'not a pattern that can be used');
    }
    if (!pattern.groups.containsAll(groups)) {
      node.fail(key, 'needs the part ${groups.join(', ')}');
    }
    if (!{...groups, ...also}.containsAll(pattern.groups)) {
      node.fail(key, 'unknown part');
    }
    return pattern;
  }

  BotSigns _signs(String? serviceName) {
    final node = _top.node('identify');
    if (node == null) return BotSigns(called: {?serviceName});
    final names = [
      for (final name in node.list('called'))
        name is String &&
                name.isNotEmpty &&
                name.length <= 40 &&
                isVisibleLine(name)
            ? name
            : node.fail('called', 'not allowed'),
    ];
    final signs = BotSigns(
      bots: node.words('bots', _word),
      protocols: node.words('protocols', _word),
      programs: node.words('programs', _word),
      called: names.isEmpty ? {?serviceName} : {...names},
      welcome: _pattern(node, 'welcome', also: {'service'}),
      ghosts: _pattern(node, 'ghosts'),
    );
    node.done();
    return signs;
  }

  List<BotLogin> _logins(Map<String, WebPage> web) {
    final result = <BotLogin>[];
    for (final node in _top.nodes('logins')) {
      final flow = node.need('flow', node.text('flow', like: _flow));
      if (result.any((login) => login.flow == flow)) {
        node.fail('flow', 'twice');
      }
      final own = node.node('action');
      result.add(
        BotLogin(
          flow: flow,
          kind: node.need('kind', node.oneOf('kind', SignInKind.values)),
          isRecommended: node.flag('recommended'),
          isForExperts: node.flag('expert'),
          action: own == null ? null : _action(own, 'login', web),
        ),
      );
      node.done();
    }
    if (result.length > _maxEntries) _top.fail('logins', 'too many entries');
    return result;
  }

  BotAction _action(_Node node, String name, Map<String, WebPage> web) {
    final send = node.need('send', node.text('send'));
    final params = node.each('params', (all, name) {
      if (!_paramName.hasMatch(name)) all.fail(name, 'not allowed');
      return _param(all.need(name, all.node(name)), web);
    });
    final gaps = [for (final gap in commandGap.allMatches(send)) gap[1]!];
    if (gaps.length != gaps.toSet().length ||
        !gaps.toSet().containsAll(params.keys) ||
        !params.keys.toSet().containsAll(gaps) ||
        send.replaceAll(commandGap, '').contains(RegExp('[{}]'))) {
      node.fail('send', 'does not fit its params');
    }
    // Free text may hold spaces, so nothing may come after it.
    for (final gap in gaps) {
      final kind = params[gap]!.kind;
      if (kind == ParamKind.text && !send.endsWith('{$gap}')) {
        node.fail('send', 'text has to be last');
      }
    }
    if (send.startsWith('{') || send.trim() != send) {
      node.fail('send', 'has to start with a command');
    }
    final action = BotAction(
      name: name,
      send: send,
      place: node.oneOf('where', CommandPlace.values) ?? CommandPlace.bot,
      params: params,
      timeout: Duration(seconds: node.number('timeout', 5, 900) ?? 30),
      replies: _rules(node),
      group: _group(node.node('group')),
    );
    node.done();
    return action;
  }

  GroupNeeds? _group(_Node? node) {
    if (node == null) return null;
    final needs = GroupNeeds(
      minPeople: node.number('minPeople', 0, 100) ?? 1,
      name: node.oneOf('name', GroupName.values) ?? GroupName.optional,
      maxName: node.number('maxName', 1, 1000),
    );
    node.done();
    return needs;
  }

  CommandParam _param(_Node node, Map<String, WebPage> web) {
    final kind = node.need('kind', node.oneOf('kind', ParamKind.values));
    final accepts = <PersonKind>{
      for (final word in node.words('accepts', _word))
        PersonKind.values.asNameMap()[word] ??
            node.fail('accepts', 'unknown value'),
    };
    if ((kind == ParamKind.person) != accepts.isNotEmpty) {
      node.fail('accepts', 'belongs to a person, and only there');
    }
    final page = node.text('web', like: _id);
    if (page != null && (!web.containsKey(page) || kind != ParamKind.secret)) {
      node.fail('web', 'no such page');
    }
    final param = CommandParam(
      kind: kind,
      pattern: _pattern(node, 'pattern'),
      accepts: accepts,
      web: page,
    );
    node.done();
    return param;
  }

  List<ReplyRule> _rules(_Node parent) => [
    for (final node in parent.nodes('replies')) _rule(node),
  ];

  ReplyRule _rule(_Node node) {
    final then = node.need('then', node.oneOf('then', ReplyKind.values));
    final when = node.need(
      'when',
      _pattern(
        node,
        'when',
        groups: switch (then) {
          ReplyKind.qr || ReplyKind.code || ReplyKind.emoji => {'data'},
          ReplyKind.web => {'url'},
          ReplyKind.ask => {'field'},
          _ => const {},
        },
        also: switch (then) {
          ReplyKind.done => const {
            'id',
            'name',
            'user',
            'room',
            'program',
            'version',
            'remark',
          },
          ReplyKind.ask => const {'hint', 'options', 'skip'},
          ReplyKind.items => const {'list'},
          _ => const {},
        },
      ),
    );
    final hasList =
        when.groups.contains('list') || when.groups.contains('options');
    final each = _pattern(
      node,
      'each',
      groups: {then == ReplyKind.ask ? 'value' : 'id'},
      also: then == ReplyKind.ask
          ? const {'name'}
          : const {'name', 'state', 'user', 'room'},
    );
    if (hasList != (each != null)) {
      node.fail('each', 'belongs to the part list or options');
    }
    final reason = node.oneOf('reason', FailReason.values);
    final hasReason = then == ReplyKind.fail || then == ReplyKind.retry;
    if (hasReason != (reason != null) || !(reason?.isFromBot ?? true)) {
      node.fail('reason', 'does not fit');
    }
    if (then == ReplyKind.done || then == ReplyKind.items) {
      if (_failures.any(when.matches)) {
        node.fail('when', 'takes a failure for a success');
      }
    }
    final rule = ReplyRule(
      when: when,
      then: then,
      isImage: node.flag('image'),
      each: each,
      reason: reason,
      state: node.text('state', like: _word),
    );
    if (rule.isImage != (then == ReplyKind.qr)) {
      node.fail('image', 'belongs to a QR code');
    }
    if (rule.state != null && then != ReplyKind.items) {
      node.fail('state', 'belongs to a list');
    }
    node.done();
    return rule;
  }

  WebPage _web(_Node all, String name) {
    if (!_id.hasMatch(name)) all.fail(name, 'not allowed');
    final node = all.need(name, all.node(name));
    final domains = {
      for (final domain in node.list('domains'))
        domain is String && isDomain(domain)
            ? domain
            : node.fail('domains', 'not allowed'),
    };
    final start = node.need('url', node.text('url'));
    final host = secureHost(start);
    if (host == null || !domains.any((domain) => isWithin(host, domain))) {
      node.fail('url', 'outside its domains');
    }
    final values = [
      for (final value in node.nodes('values')) _webValue(value, domains),
    ];
    if (values.isEmpty) node.fail('values', 'missing');
    if (values.map((value) => value.id).toSet().length != values.length) {
      node.fail('values', 'twice');
    }
    final page = WebPage(
      start: Uri.parse(start),
      domains: domains,
      values: values,
      finishedAt: _pattern(node, 'done'),
      asDesktop: node.flag('desktop'),
    );
    node.done();
    return page;
  }

  WebValue _webValue(_Node node, Set<String> domains) {
    final id = node.need('name', node.text('name', like: _word));
    final value = WebValue(
      id: id,
      places: [
        _webPlace(node, id, domains),
        for (final other in node.nodes('or'))
          _webPlace(other, id, domains, isWhole: true),
      ],
      pattern: _pattern(node, 'pattern'),
      isOptional: node.flag('optional'),
    );
    node.done();
    return value;
  }

  WebPlace _webPlace(
    _Node node,
    String id,
    Set<String> domains, {
    bool isWhole = false,
  }) {
    final source = node.need('from', node.oneOf('from', WebSource.values));
    final key = node.text('key', like: _word);
    if (source == WebSource.header && key == null) node.fail('key', 'missing');
    final domain = node.text('domain');
    if (domain != null && !domains.any((own) => isWithin(domain, own))) {
      node.fail('domain', 'outside the domains of the page');
    }
    final place = WebPlace(
      source: source,
      key: key ?? id,
      domain: domain,
      url: _pattern(node, 'url'),
    );
    if (isWhole) node.done();
    return place;
  }

  /// An address must lead to one page only.
  void _checkDomains(Map<String, WebPage> web) {
    final seen = <String>[];
    for (final MapEntry(:key, :value) in web.entries) {
      for (final domain in value.domains) {
        if (seen.any((old) => isWithin(old, domain) || isWithin(domain, old))) {
          throw ProfileException('web.$key.domains', 'overlap');
        }
      }
      seen.addAll(value.domains);
    }
  }
}
