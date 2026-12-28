// Runs the injected panel as a component, with the barrel and react stubbed, so the
// checks exercise the payload the gates actually write rather than a copy of it.
//
// Capture bytes stand in for names the page assigns, and expanding them to names no
// Steam build would pick keeps a check from passing only for the letters one build
// happened to use.
'use strict';
const fs = require('fs');
const { execFileSync } = require('child_process');

// In the ES module form capture 4 is the section component itself and the bound names are
// the dropdown and the checkbox. They expand to names the panel body also declares, the
// collision a minifier is free to produce.
const CAPS = { '\u0003': 'R0', '\u0004': 'B0', '\u0012': 'U', '\u0013': 'fn' };
const expand = s => s.replace(/[\u0001-\u0008\u0012\u0013]/g, c => {
  if (!(c in CAPS)) throw new Error('payload uses unbound capture ' + c.charCodeAt(0));
  return CAPS[c];
});

const mk = (type, props) => ({ type, props });
const react = { jsx: mk, jsxs: mk, Fragment: 'Fragment' };
const barrel = { XY: 'Section', m: 'Dropdown', Yh: 'Toggle' };

// The shapes take the payload in different forms and bind different names, which is the
// whole of the difference between them. names lists components a form reads one by one.
const FORMS = {
  component: { arg: 'component', react: 'i',  barrel: 'c'  },
  statement: { arg: 'statement', react: 'R0', barrel: 'B0' },
  'statement-esm': { arg: 'statement-esm', react: 'R0', names: { B0: 'XY', U: 'm', fn: 'Yh' } },
};

function panel(emit, form) {
  const raw = execFileSync(emit, [form], { encoding: 'utf8' }).trim();
  const src = form === 'component'
    ? 'var ' + raw.replace(/,$/, '')
    : expand(raw).replace(/;$/, '');
  const f = FORMS[form];
  const written = [];
  const SteamClient = {
    Apps: { SetAppLaunchOptions: (appid, opts) => written.push({ appid, opts }) },
  };
  const names = f.names ? Object.keys(f.names) : [f.barrel];
  const values = f.names ? names.map(n => barrel[f.names[n]]) : [barrel];
  const build = new Function(f.react, ...names, 'SteamClient', src + '\nreturn MSCXOpts;');
  return { render: build(react, ...values, SteamClient), written };
}

// Function components are resolved rather than recorded, so a check sees the nodes the
// page ends up with and not the wrappers on the way there.
function walk(node, out = []) {
  if (!node || typeof node !== 'object') return out;
  if (Array.isArray(node)) { node.forEach(c => walk(c, out)); return out; }
  if (typeof node.type === 'function') return walk(node.type(node.props), out);
  if (node.type) out.push(node);
  if (node.props && node.props.children) walk(node.props.children, out);
  return out;
}

function details(launchOptions, over) {
  return Object.assign({
    unAppID: 287700,
    vecPlatforms: ['windows'],
    strCompatToolName: 'notproton',
    strLaunchOptions: launchOptions,
  }, over || {});
}

function runner(name) {
  let failed = 0;
  return {
    ok(cond, what) {
      if (!cond) failed++;
      console.log(`  ${cond ? 'PASS' : 'FAIL'}  [${name}] ${what}`);
    },
    get failed() { return failed; },
  };
}

module.exports = { panel, walk, details, runner, expand, FORMS };
