@TestOn('vm')
library;

// The first choice of the visitor on a control bound to a lazy state: the
// event that wakes the state also wires its bindings, which write the state's
// own value on the control. The method gets what the visitor chose, and the
// control shows it as after any later choice. Runs on a fake DOM in node, the
// runtime as written and minified.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:thor_engine/src/lite_bundle.dart';

final _hasNode = Process.runSync('node', ['--version']).exitCode == 0;

const _page = r'''
globalThis.window = globalThis;
const all = [], listeners = {};
const hits = (e, sel) => sel.split(',').some((s) => [...s.matchAll(/\[([\w-]+)\]/g)].every((m) => e.hasAttribute(m[1])));
const root = {
  addEventListener(t, f) { listeners[t] = f; },
  matches: () => false,
  querySelectorAll: (sel) => all.filter((e) => hits(e, sel)),
};
globalThis.MutationObserver = class { observe() {} };
globalThis.addEventListener = () => {};
globalThis.document = {
  documentElement: root, cookie: '', querySelectorAll: () => [], querySelector: () => null,
  getElementById: () => null, dispatchEvent() {}, createElement: () => ({}),
};
globalThis.CustomEvent = class {};
class El {
  constructor(tagName, attrs = {}, own = {}, parent = null) {
    this.a = Object.assign(Object.create(null), attrs);
    this.parentElement = parent;
    this.isConnected = true;
    this.nodeType = 1;
    this.tagName = tagName;
    this.writes = [];
    Object.assign(this, own);
    all.push(this);
  }
  matches(sel) { return hits(this, sel); }
  querySelectorAll(sel) { return sel === 'input[type=radio]' ? all.filter((e) => e.parentElement === this) : []; }
  getAttribute(n) { return n in this.a ? this.a[n] : null; }
  hasAttribute(n) { return n in this.a; }
  setAttribute(n, v) { this.a[n] = `${v}`; }
  removeAttribute(n) { delete this.a[n]; }
  closest(sel) {
    for (let e = this; e; e = e.parentElement) if (hits(e, sel)) return e;
    return null;
  }
}
const fire = (target, type) => listeners[type]({ type, target, preventDefault() {} });
const errors = [];
globalThis.reportError = (x) => errors.push(x.message);
''';

/// `choose` keeps what it gets, `note` only records it.
const _state = r'''
const got = [];
thor.def('Device', ($) => {
  const id = $.state('id', 'phone'), on = $.state('on', false);
  return {
    id: () => id.value,
    choose: (v) => { got.push(v); id.value = v; },
    note: (v) => { got.push(v); },
    on: () => on.value,
    turn: (v) => { got.push(v); on.value = v === 'true'; },
  };
});
''';

Map<String, Object?> _run(String script, {required bool minify}) {
  final bundle = liteBundle(
    runtime: File('lib/lite/runtime.js').readAsStringSync(),
    parts: {
      for (final p in ['attributes', 'variables'])
        p: File('lib/lite/parts/$p.js').readAsStringSync(),
    },
    stateJs: _state,
    minify: minify,
  );
  final js =
      '$_page\n$bundle\n(async () => {\nawait new Promise((r) => setTimeout(r));\n'
      'const out = {};\n$script\nout.got = got;\nout.errors = errors;\n'
      'console.log(JSON.stringify(out));\nprocess.exit(0);\n})();';
  final r = Process.runSync('node', ['-e', js]);
  if (r.exitCode != 0) fail('node failed:\n${r.stderr}');
  return jsonDecode((r.stdout as String).trim()) as Map<String, Object?>;
}

void main() {
  for (final minify in [false, true]) {
    group(
      minify ? 'minified' : 'as written',
      skip: _hasNode ? false : 'needs node',
      () {
        test('a select gives its first choice, not the state value', () {
          final out = _run(r'''
const select = new El('SELECT', { 'data-tca': 'value:Device.id', 'data-t-on': 'change:Device.choose' }, { value: 'phone' });
select.value = 'tablet';
fire(select, 'change');
out.first = select.value;
select.value = 'watch';
fire(select, 'change');
out.second = select.value;
''', minify: minify);
          expect(out['got'], ['tablet', 'watch']);
          expect(out['first'], 'tablet');
          expect(out['second'], 'watch');
          expect(out['errors'], isEmpty);
        });

        test('a choice the method does not keep shows as a later one does', () {
          final out = _run(r'''
const select = new El('SELECT', { 'data-tca': 'value:Device.id', 'data-t-on': 'change:Device.note' }, { value: 'phone' });
out.shown = [];
for (const v of ['tablet', 'watch']) {
  select.value = v;
  fire(select, 'change');
  out.shown.push(select.value);
}
''', minify: minify);
          expect(out['got'], ['tablet', 'watch']);
          expect(out['shown'], ['tablet', 'watch']);
        });

        test('another control bound to the state still gets its value', () {
          final out = _run(r'''
const select = new El('SELECT', { 'data-tca': 'value:Device.id', 'data-t-on': 'change:Device.choose' }, { value: 'phone' });
const other = new El('SELECT', { 'data-tca': 'value:Device.id' }, { value: 'watch' });
select.value = 'tablet';
fire(select, 'change');
out.other = other.value;
''', minify: minify);
          expect(out['other'], 'tablet');
        });

        test('a checkbox gives its first click', () {
          final out = _run(r'''
const box = new El('INPUT', { 'data-tca': 'checked:Device.on', 'data-t-on': 'change:Device.turn' }, { type: 'checkbox', value: 'on', checked: false });
out.shown = [];
for (const v of [true, false]) {
  box.checked = v;
  fire(box, 'change');
  out.shown.push(box.checked);
}
''', minify: minify);
          expect(out['got'], ['true', 'false']);
          expect(out['shown'], [true, false]);
        });

        test('a slider gives its first move', () {
          final out = _run(r'''
const range = new El('INPUT', { 'data-tca': 'value:Device.id', 'data-t-on': 'input:Device.choose' }, { type: 'range', value: '10' });
range.value = '25';
fire(range, 'input');
out.shown = range.value;
''', minify: minify);
          expect(out['got'], ['25']);
          expect(out['shown'], '25');
        });

        test('a click that only wakes the state leaves the state value', () {
          final out = _run(r'''
const field = new El('INPUT', { 'data-tca': 'value:Device.id', 'data-t-on': 'click:Device.note' }, { type: 'text', value: 'drawn' });
fire(field, 'click');
out.shown = field.value;
''', minify: minify);
          expect(out['shown'], 'phone');
          expect(out['errors'], isEmpty);
        });

        test('a group of radios keeps the one that was picked', () {
          final out = _run(r'''
const group = new El('DIV', { role: 'radiogroup', 'data-tca': 'value:Device.id', 'data-t-on': 'change:Device.note' });
const radio = (value, checked) => {
  const el = new El('INPUT', {}, { type: 'radio', value }, group);
  let on = checked;
  // One at a time, as the browser does.
  Object.defineProperty(el, 'checked', { get: () => on, set: (v) => { if (v) for (const r of radios) if (r !== el) r.checked = false; on = v; } });
  return el;
};
const radios = [];
radios.push(radio('phone', true), radio('tablet', false));
radios[1].checked = true;
fire(radios[1], 'change');
out.checked = radios.map((r) => r.checked);
''', minify: minify);
          expect(out['got'], ['tablet']);
          expect(out['checked'], [false, true]);
        });
      },
    );
  }
}
