const assert = require('assert');
const fs = require('fs');
const vm = require('vm');
const html = fs.readFileSync('LastFmGuidance/HTML/EN/plugins/LastFmGuidance/settings/lastfmguidance.html', 'utf8');
const source = html.match(/<script>\s*([\s\S]*?)<\/script>/)[1].replace(/\[%[\s\S]*?%\]/g, '0');
const elements = new Map();
function element(id) {
  if (!elements.has(id)) elements.set(id, {id, value:'', style:{}, disabled:false, checked:false, handlers:{},
    classList:{toggle(){}, contains(){return false;}}, setAttribute(){}, getAttribute(){return '0';},
    setCustomValidity(value){this.validity = value;}, addEventListener(type, cb){this.handlers[type]=cb;}});
  return elements.get(id);
}
element('lastfm-guidance-source').value = 'lastmix';
element('lastfm-guidance-data-budget').value = '100';
const context = {document:{getElementById:element}, window:{localStorage:{getItem(){return null;},setItem(){}},
  location:{hostname:'localhost'},confirm(){return true;}},
  fetch:async()=>({ok:true,json:async()=>({result:{running:0,paused:0}})}), setInterval(){return 1;},clearInterval(){},
  Date,Number,String,parseInt,console};
vm.runInNewContext(source, context);
const sourceControl = element('lastfm-guidance-source');
assert.notStrictEqual(element('lastfm-guidance-graph-section').style.display, 'none');
assert.strictEqual(element('lastfm-guidance-start').disabled, true);
assert.notStrictEqual(element('lastfm-guidance-compact').disabled, true);
assert.notStrictEqual(element('lastfm-guidance-delete').disabled, true);
assert.strictEqual(element('lastfm-guidance-lastmix-limit-note').style.display, '');
sourceControl.value = 'api_key'; sourceControl.handlers.change();
assert.strictEqual(element('lastfm-guidance-start').disabled, false);
assert.strictEqual(element('lastfm-guidance-lastmix-limit-note').style.display, 'none');
sourceControl.value = 'lastmix'; sourceControl.handlers.change();
assert.strictEqual(element('lastfm-guidance-start').disabled, true);
element('lastfm-guidance-data-budget').value = '101';
element('lastfm-guidance-data-budget').handlers.input();
assert.strictEqual(element('lastfm-guidance-budget-warning').style.display, '');
console.log('LastMix graph settings behaviour: ok');
