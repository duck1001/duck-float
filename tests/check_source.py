#!/usr/bin/env python3
"""Static checks only. No SDK, compiler, Makefile execution, device or network."""
import itertools
import math
import plistlib
import re
import struct
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SB = ROOT / 'gracesplit'
PREF = ROOT / 'gracesplitprefs'
DOMAIN = 'com.duck.splitview'
VER = '0.0.3'
PACKAGE_VER = VER + '-1'
NAME = 'FloatDock'


def load(rel):
    return plistlib.loads((ROOT / rel).read_bytes())


def check(condition, description):
    if not condition:
        raise ValueError(description)


def source_files():
    result = subprocess.run(['rg', '--files', '-g', '*.h', '-g', '*.m', 'gracesplit',
                             'gracesplit-app', 'gracesplitprefs'], cwd=ROOT,
                            check=True, stdout=subprocess.PIPE, text=True)
    return [ROOT / path for path in sorted(result.stdout.splitlines())]


# Skip strings, character literals and C comments before checking nested delimiters.
LEXER = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'', re.S)


def balanced(path, source):
    plain = LEXER.sub(lambda m: '\n' * m[0].count('\n'), source)
    pairs = {')': '(', ']': '[', '}': '{'}
    stack = []
    for n, line in enumerate(plain.splitlines(), 1):
        for c in line:
            if c in '([{':
                stack.append((c, n))
            elif c in pairs:
                check(stack and stack.pop()[0] == pairs[c], f'{path}:{n} unmatched {c}')
    check(not stack, f'{path}: unmatched {stack[-3:]}')
    check(len(re.findall(r'@(?:interface|implementation)\b', plain)) ==
          len(re.findall(r'@end\b', plain)), f'{path} ObjC class boundaries')
    return plain


paths = source_files()
files = {p: p.read_text() for p in paths}
clean = {p: balanced(p, source) for p, source in files.items()}
print('OK  Objective-C / header structural checks:', len(paths))
control = dict(line.split(': ', 1) for line in (ROOT / 'control').read_text().splitlines() if ': ' in line)
check((control['Package'], control['Version'], control['Name']) == (DOMAIN, PACKAGE_VER, NAME), 'control')
info = load('gracesplitprefs/Resources/Info.plist')
entry = load('layout/Library/PreferenceLoader/Preferences/gracesplit.plist')['entry']
check(info['CFBundleIdentifier'] == DOMAIN + '.prefs' and info['CFBundleDisplayName'] == NAME, 'Info')
check(info['CFBundleVersion'] == info['CFBundleShortVersionString'] == VER, 'version')
check(entry['label'] == NAME and entry['detail'] == info['NSPrincipalClass'] and
      entry['bundle'] == info['CFBundleExecutable'], 'PreferenceLoader entry')
check(load('gracesplit.plist')['Filter']['Bundles'] == ['com.apple.springboard'], 'SpringBoard filter')
check(load('gracesplit-app.plist')['Filter']['Bundles'] == ['com.apple.UIKit'], 'app filter')
rows = load('gracesplitprefs/Resources/GraceSplit.plist')['items']
keys = [r for r in rows if 'key' in r]
check(len(keys) == len({r['key'] for r in keys}), 'duplicate root preferences')
for r in keys:
    check(r.get('defaults') == DOMAIN and r.get('PostNotification') == DOMAIN+'.settingschanged', r['key'])
defaults = {r['key']:r.get('default') for r in keys}
feature_defaults = (PREF/'GSFeaturePrefsController.m').read_text()
check(defaults == {'enabled': True}, 'root startup defaults')
check(feature_defaults.count('GSFPToggle(@"默认居中",@"duckCenter"') == 1, 'single center toggle')
for key in ('holdPair','duckKeep','duckCorner','duckTapClose','duckBottom'):
    check(re.search(r'@"'+key+r'":@YES', feature_defaults), 'feature default '+key)
check(re.search(r'@"duckSchedule":@YES', feature_defaults) and
      re.search(r'@"duckClassic":@NO', feature_defaults) and
      re.search(r'@"duckCount":@4', feature_defaults) and
      re.search(r'@"duckRight":@0', feature_defaults), 'gesture and shelf defaults')
check(not set(defaults).intersection({'compactKeyboard','kbToolbar','kbWxGlobe','kbSpaceMic','kbDockHeight','floatScale','floatOnly','bannerPair'}), 'retired controls')
links = [r for r in rows if r['cell']=='PSLinkCell']
check(all('detail' not in r for r in links), 'custom UIKit pages must bypass Preferences factory')
detail = {r['duckPage'] for r in links}
primary = {'GSFloatPrefsController', 'GSArcPrefsController', 'GSFunctionsPrefsController'}
secondary = {'GSOpenPrefsController','GSGesturePrefsController','GSSchedulePrefsController',
             'GSKeyboardPrefsController','GSNotificationPrefsController','GSShadowPrefsController'}
expected = primary | secondary
check(detail == primary and [r['label'] for r in links] == ['浮窗','Arc','功能设置'], 'three settings entries')
root = files[PREF/'GraceSplitListController.m']
check('didSelectRowAtIndexPath:' in root and 'initWithRootViewController:child' in root and 'footerText' not in root, 'settings navigation')
for page in primary: check('@"'+page+'": ['+page+' class]' in root, 'route '+page)
for page in secondary: check(re.search(r'GSPrefsLink\(self,[^,]+,'+page+r'\.class\)', feature_defaults), 'subpage '+page)
prefs = '\n'.join(s for p,s in files.items() if p.parent == PREF and p.suffix == '.m')
for cls in expected:
    check(prefs.count('@implementation '+cls) == 1, cls)
print('OK  5 plists, package, defaults,', len(keys), 'root keys and', len(expected), 'UIKit pages')

sizes=[]
for i,suffix in enumerate(('', '@2x', '@3x'), 1):
    png = (PREF / 'Resources' / entry['icon'].replace('.png', suffix+'.png')).read_bytes()
    check(png[:8] == b'\x89PNG\r\n\x1a\n' and struct.unpack('>II', png[16:24]) == (29*i,29*i), 'PNG '+suffix)
    sizes.append(len(png))
print('OK  PNG 29/58/87:', sizes, 'total', sum(sizes), 'bytes')

runtime = '\n'.join(s for p,s in files.items() if p.parent == SB)
appside = files[ROOT/'gracesplit-app/gracesplit-app.m']
check('com.zer0.gracesplit' not in runtime + appside + prefs, 'legacy domain')
check('$(wildcard gracesplit/*.m)' in (ROOT/'Makefile').read_text(), 'tweak source inclusion')
check('$(wildcard *.m)' in (PREF/'Makefile').read_text(), 'prefs source inclusion')
public = clean[SB/'GSFloatFeatures.h'] + '\n' + clean[SB/'GSExternalKeyboard.h']
impl = '\n'.join(s for p,s in clean.items() if p.parent == SB and p.suffix == '.m')
defined = re.findall(r'^(?:void|BOOL|UIView\s*\*|NSString\s*\*)\s*(GS\w+)\s*\(', public, re.M)
for name in defined:
    count = len(re.findall(r'^(?:void|BOOL|UIView\s*\*|NSString\s*\*)\s*'+name+r'\s*\(', impl, re.M))
    check(count == 1, f'{name} definitions: {count}')
check(len(defined) >= 23, 'extension interface scan')
scheduler = files[SB/'GSScheduler.m']
check('panel.right ? inset : r.width - badge - inset' in scheduler, 'preview badge opposite rail')
check('gsFloatCornerRadius(cell.item.scale)' in scheduler, 'preview shares main radius')
for height in range(30, 201):
    for width in (56, 78, 100):
        badge = min(22, int(min(width, height) * .32))
        radius = min(48, min(width, height) * .42)
        inset = max(5, int(radius * .30 + .9999))
        left, right, y = inset, width - badge - inset, height - badge - inset
        check(left < right and left + right + badge == width and y > 0, 'mirrored badge within preview')
check(not any(x in runtime for x in ('gsUpdateRing(', 'gsStartRingSpin(', 'ringGradient')), 'removed float progress ring')
restore = files[SB/'GraceSplit03.m'].split('void gsSetMinimized(', 1)[1].split('void gsCloseItemForBundle(', 1)[0]
check(restore.index('gsLayoutFloatWindow(item);') < restore.index('window.hidden = NO;'), 'relayout before reveal')
arc = files[SB/'GSArcLauncher.m']
check('gsPlaceSidebarWindow(rect, window, window.hotspot)' in arc and 'marker.hotspot : nil' in arc,
      'Arc hit target and drawing share host geometry')

for symbol in ('GSScheduleInsets','GSScheduleTopInset','GSScheduleSwitchSide'):
    check(symbol+'(' in scheduler, 'scheduler definition '+symbol)
required = {
    'GraceSplit01.m': ['GSExternalSetSceneFocusRequest(', 'GSExternalKeyboardContainsFixedPoint(', 'GSKeyboardDidTouchItem(best)', 'GSInvalidateFloatRequests()'],
    'GraceSplit02.m': ['GSKeyboardWillLayoutItem(item)', 'GSKeyboardDidLayoutItem(item)', 'GSResolveFloatLaunch(', 'GSRestoreFloatLayout(item)', 'GSApplyFloatShadow(item)'],
    'GraceSplit03.m': ['GSKeyboardTick()', 'GSKeyboardWillRemoveItem(item)', 'GSKeyboardWillMinimizeItem(item)', 'GSRestoreFloatLayout(item)'],
    'GraceSplit04.m': ['GSReloadFeaturePreferences()', 'GSFeaturePreferencesChanged()', 'GSInvalidateFloatRequests()'],
    'GSFloatFeatures.m': ['GSArcPreferencesChanged()', 'GSKeyboardPreferencesChanged()', 'GSNotificationPreferencesChanged()', 'GSSwitchSplitWithResult('],
    'GSArcLauncher.m': ['GSSystemGestureSurface()', 'GSPerformAction(', 'GSArcHitTest('],
    'GSNotificationGesture.m': ['GSPerformAction(', 'gsOpenURLInBackground(', '[super reset]'],
}
for filename, tokens in required.items():
    for token in tokens:
        check(token in clean[SB/filename], filename+': '+token)
print('OK  shared extension declarations:',len(defined),'; key integration points:',sum(map(len,required.values())))

feature_keys = '''arcEnabled arcSide arcAppLayers arcToolLayers arcApplications arcTools
arcEdgeMargin arcTriggerSize arcSensitivity arcHideDuringCapture arcExcludedApps arcUseSystemGesture
shadowEnabled shadowColor shadowOpacity shadowBlur shadowSpread shadowOffsetX shadowOffsetY shadowInactiveFactor
shadowDarkSeparate shadowDarkColor shadowDarkOpacity keyboardPlacement keyboardAvoidance
keyboardAppModes notificationPullAction notificationPullDistance'''.split()
for key in feature_keys:
    quoted = '"' + key + '"'
    check(quoted in prefs and quoted in runtime, 'missing UI or runtime key: '+key)
channels = ['keyboard.report','keyboard.floatlease','keyboard.query.%d','keyboard.v1.%d.']
for channel in channels:
    key = '"' + DOMAIN + '.' + channel + '"'
    check(key in runtime and key in appside + files[SB/'GSExternalKeyboard.h'], 'IPC: ' + channel)
check(not re.search(r'gsHaptic|AudioServicesPlay|UIImpactFeedbackGenerator|UINotificationFeedbackGenerator', clean[SB/'GSArcLauncher.m']), 'Arc audio or haptics')
print('OK  paired feature keys:',len(feature_keys),'; paired keyboard channel names:',len(channels))

# Independent affine/coordinate and quarter-point metadata models, not execution of UIKit.
count = 0
for w,h in ((375,667),(390,844),(430,932),(768,1024)):
    for orientation in range(1,5):
        t = [(1,0,0,1,0,0),(-1,0,0,-1,w,h),(0,-1,1,0,0,h),(0,1,-1,0,w,0)][orientation-1]
        a,b,c,d,tx,ty=t
        width,height=(h,w) if orientation >= 3 else (w,h)
        for x,y in itertools.product((0,.25,width/2,width),(0,.75,height/2,height)):
            fx,fy=a*x+c*y+tx,b*x+d*y+ty
            check(0<=fx<=w and 0<=fy<=h and (a*(fx-tx)+b*(fy-ty),c*(fx-tx)+d*(fy-ty))==(x,y),'coordinate round trip')
            count += 1
for value in range(-32768,32768,23):
    raw = value & 65535
    check((raw-65536 if raw>=32768 else raw)*.25 == .25*value, 'signed quarter point')
print('OK  host orientation round-trip model:',count,'points; signed metadata boundaries sampled')
# Mirror the Arc formula in Python to catch edge cases in the design. This
# deliberately does not claim to execute the C header or gesture recognizers.
layouts = 0
for bounds, side, margin, sensitivity, apps, tools in itertools.product(
        ((375,667,0,20,0),(667,375,0,20,0),(390,844,0,47,34),(844,390,47,0,21)),
        (-1,1), (0,9,40), (.5,1,2), range(5), range(4)):
    rings = apps + tools
    if not rings:
        continue
    w,h,inset,top,bottom = bounds
    ox = w - inset - margin if side < 0 else inset + margin
    oy = h - bottom - margin
    max_radius = min(w-2*inset-margin,oy-top)-12
    outer = min(max_radius,390,(44+48*rings)/math.sqrt(sensitivity))
    dead = min(44/math.sqrt(sensitivity),outer*.24)
    step = (outer-dead)/rings
    size = max(12,min(42,.7*step))
    for ring in range(rings):
        radius = dead+(ring+.5)*step
        slots = max(6 if ring < tools else 3,min(12,math.floor(math.pi/2*radius/(size+10))))
        for i in range(slots):
            phi = math.pi/2*(i+.5)/slots
            x,y = ox+side*radius*math.cos(phi),oy-radius*math.sin(phi)
            dx,dy = (x-ox)*side,oy-y
            check(0 <= x <= w and 0 <= y <= h, 'Arc slot screen bounds')
            check(math.floor((math.hypot(dx,dy)-dead)/step)==ring and
                  math.floor(math.atan2(dy,dx)/(math.pi/2)*slots)==i,'Arc slot center round trip')
    layouts += 1
print('OK  mirrored Arc geometry model:',layouts,'nonempty layouts')
print('STATIC ONLY: no Objective-C build, package installation or device test.')
