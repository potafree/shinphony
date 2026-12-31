#!/usr/bin/env python3
"""A trace-v1 bundle -> a TLA+ trace for formal/push/TraceCheck_<Module>.tla.

Usage:
  tool/trace_to_tla.py BUNDLE.json OUT_DIR [--module LiveActivity] [--set NAME=VALUE ...]

Writes OUT_DIR/<TC_name>.tla (the trace, as a module that EXTENDS
TraceCheck_<Module>) and OUT_DIR/<TC_name>.cfg, and prints <TC_name>. Ids are
hashed to small model values per bundle: sessions -> "s1", "s2", ... in the
order they appear; events -> 1..n in the order the Hook made them (`at`
order). Mapping and its limits: formal/push/README.md, "Trace check".

Exit 2 with a reason on stderr when the bundle cannot be mapped.
"""
import argparse
import json
import pathlib
import re
import sys

LIFECYCLE = {'session_started', 'session_ended'}
# The model knows three turn categories; only turn vs lifecycle matters to it.
TURN = {
    'task_started': 'task_started', 'tool_running': 'task_started', 'tool_finished': 'task_started',
    'question': 'question', 'approval_required': 'question',
}
TRACE_HOST = re.compile(r'^[0-9a-f]{12}$')


class Unmappable(Exception):
    pass


def model_category(category):
    if category in LIFECYCLE:
        return category
    if category is None:
        raise Unmappable('a push without a category')
    return TURN.get(category, 'task_complete')


def followed_host(bundle):
    world = bundle.get('world') or {}
    host = (world.get('app') or {}).get('liveActivity') or (bundle.get('scenario') or {}).get('follow')
    if not host:
        raise Unmappable('the bundle names no followed host (world.app.liveActivity): no Live Activity to check')
    return host


def pairings(bundle):
    return {p['host']: p for p in (bundle.get('world') or {}).get('pairings') or []}


def record_host(record, known, previous=None):
    """The pairing a deliver/relay record belongs to. Older exports redacted
    data.host to example-host: then the pairing kind names it when only one
    pairing has that kind, and a relay record belongs to the deliver record
    just before it."""
    data = record.get('data') or {}
    host = data.get('host')
    if host and TRACE_HOST.match(host):
        return host
    if record['layer'] == 'relay' and previous is not None and previous['event'] == record['event']:
        return record_host(previous, known)
    if len(known) == 1:
        return next(iter(known))
    kind = [h for h, p in known.items() if p.get('pairing') == data.get('pairing')]
    if record['layer'] == 'hook' and len(kind) == 1:
        return kind[0]
    raise Unmappable(f'record {record.get("step")} of event {record["event"][:8]} names no trace host')


def live_activity_trace(bundle):
    """Steps for TraceCheck_LiveActivity: start, make, intake, shows."""
    follow = followed_host(bundle)
    known = pairings(bundle)
    pairing = (known.get(follow) or {}).get('pairing') or bundle.get('pairing') or 'private'
    relay_session_known = pairing != 'private'  # plain and private+lines send details.session
    hook = bundle.get('hook') or []
    has_relay = any(r['layer'] == 'relay' for r in hook)
    full_live = any((r.get('data') or {}).get('live') in ('took', 'kept') for r in hook if r['layer'] == 'relay')

    # The push each event carried to the followed host (any attempt).
    pushes = {}
    for r in hook:
        data = r.get('data') or {}
        if r['layer'] == 'hook' and r['step'] == 'deliver' and data.get('push') and record_host(r, known) == follow:
            pushes.setdefault(r['event'], (data['push'], data.get('at')))

    inputs = [r for r in hook if r['layer'] == 'hook' and r['step'] == 'input']
    expected = {e['input']: e.get('shows') for e in (bundle.get('expect') or {}).get('liveActivity') or []}
    if not expected:
        raise Unmappable('no expect.liveActivity: nothing observed to pin')

    sessions, ids, input_event = {}, {}, {}
    steps = [{'op': 'start'}]
    made_at = []
    intaken = set()

    def session_of(record, push):
        key = (push.get('details') or {}).get('session') or record.get('session')
        if not relay_session_known or not key:
            return None
        return sessions.setdefault(key, f's{len(sessions) + 1}')

    def observe(index):
        if index not in expected:
            return
        shows = expected[index]
        if shows is None:
            steps.append({'op': 'shows', 'at': -1})
            return
        event = input_event.get(shows)
        if event not in ids:
            raise Unmappable(f'expect.liveActivity: input {shows} made no event for the followed host')
        steps.append({'op': 'shows', 'at': ids[event]})

    def intake(r, older, live=None):
        if r['event'] not in ids:
            raise Unmappable(f'event {r["event"][:8]} reached the relay before the Hook made it')
        if r['event'] in intaken:
            return
        intaken.add(r['event'])
        step = {'op': 'intake', 'id': ids[r['event']]}
        if live is not None:
            step['live'] = live
        elif older is not None:
            step['older'] = older
        steps.append(step)

    taken, duplicated = set(), set()
    prior = None
    for r in hook:
        if r['layer'] == 'hook' and r['step'] == 'deliver':
            prior = r
        elif r['layer'] == 'relay' and r['step'] == 'accept' and record_host(r, known, prior) == follow:
            (duplicated if (r.get('data') or {}).get('duplicate') else taken).add(r['event'])
    lost_taken = duplicated - taken

    current = -1
    deliver = None
    for r in hook:
        data = r.get('data') or {}
        if r['layer'] == 'hook' and r['step'] == 'deliver':
            deliver = r
            if (has_relay and r['event'] in lost_taken and data.get('code') in ('network_unavailable', 'invalid_response')
                    and record_host(r, known) == follow):
                intake(r, None)
        if r['layer'] == 'hook' and r['step'] == 'input':
            observe(current)
            current += 1
            input_event[current] = r['event']
            if r['event'] in pushes:
                push, at = pushes[r['event']]
                if at is not None and made_at and made_at[-1] is not None and at < made_at[-1]:
                    raise Unmappable(f'event {r["event"][:8]} was made before an earlier input (at order)')
                made_at.append(at)
                ids[r['event']] = len(ids) + 1
                steps.append({'op': 'make', 'session': session_of(r, push),
                              'cat': model_category(push.get('category'))})
        elif has_relay and r['layer'] == 'relay' and r['step'] == 'accept' and record_host(r, known, deliver) == follow:
            if not data.get('duplicate'):
                intake(r, data.get('live') == 'older_event', (data.get('live') or 'none') if full_live else None)
        elif (not has_relay and r['layer'] == 'hook' and r['step'] == 'deliver'
              and data.get('code') == 'accepted' and data.get('push') and record_host(r, known) == follow):
            intake(r, None)
    observe(current)
    if current + 1 != len((bundle.get('scenario') or {}).get('inputs') or inputs):
        raise Unmappable('the input records do not match scenario.inputs')
    if len({a is None for a in made_at}) > 1:
        raise Unmappable('some events carry data.at and some do not (an old Hook): not modelled')
    # Without `at` (Hooks before 015339d) the relay shows events in arrival order.
    has_at = all(a is not None for a in made_at)
    return steps, sessions, has_at


PRESENCE_TICK_MS = 10000
REACHABILITY = {'socket', 'timeout'}


def at_ms(record):
    at = record['at'].replace('Z', '+00:00')
    from datetime import datetime
    return int(datetime.fromisoformat(at).timestamp() * 1000)


def presence_trace(bundle):
    """Steps for TraceCheck_Presence from the Hook's records: presence.* ->
    Show + Register / Leave / an expired lease; each event -> Make, its send ->
    HookSend with `silent` pinned, then RelayDeliver. One tick = 10 s from the
    first record."""
    hook = [r for r in bundle.get('hook') or [] if r['layer'] == 'hook']
    if not any(r['step'] == 'presence' for r in hook):
        raise Unmappable('no presence records')
    t0 = at_ms(hook[0])
    steps, panes, ids = [], [], {}
    route, banner = {}, {}
    clock, viewing, lost = 0, None, False

    def tick_to(record):
        nonlocal clock
        while clock < (at_ms(record) - t0) // PRESENCE_TICK_MS:
            steps.append({'op': 'tick'})
            clock += 1

    for r in hook:
        data = r.get('data') or {}
        if r['step'] == 'decision' and r['outcome'] == 'ok':
            banner[r['event']] = data.get('visibility') == 'banner'
        elif r['step'] == 'route' and r['outcome'] == 'ok' and 'window' in data:
            if data.get('multiplexer') != 'hc':
                raise Unmappable('presence is mapped for hc panes only')
            route[r['event']] = data['window']
        elif r['step'] == 'presence':
            pane = data.get('pane')
            if data.get('kind') != 'hc' or not pane:
                raise Unmappable('a presence record without an hc pane (tmux leases name no pane)')
            if pane not in panes:
                panes.append(pane)
            tick_to(r)
            if r.get('reason') == 'presence.active':
                if viewing is not None:
                    steps.append({'op': 'leave', 'cleared': False})
                    lost = True
                steps += [{'op': 'show', 'pane': pane}, {'op': 'register', 'pane': pane}]
                viewing = pane
            elif r.get('reason') == 'presence.inactive':
                if viewing is None:
                    raise Unmappable('active:false while the phone views nothing')
                steps.append({'op': 'leave', 'cleared': bool(data.get('cleared'))})
                lost = lost or not data.get('cleared')
                viewing = None
            elif r.get('reason') == 'presence.expired':
                if viewing == pane:
                    index = max(i for i, s in enumerate(steps) if s['op'] in ('register', 'show')) + 1
                    steps.insert(index, {'op': 'leave', 'cleared': False})
                    lost, viewing = True, None
                steps.append({'op': 'expired', 'pane': pane})
        elif r['step'] == 'deliver' and r.get('reason') == 'deliver.queued':
            if r['event'] not in route:
                raise Unmappable(f'event {r["event"][:8]} has no hc route')
            tick_to(r)
            pane = route[r['event']]
            if pane not in panes:
                panes.append(pane)
            ids[r['event']] = len(ids) + 1
            steps.append({'op': 'make', 'pane': pane, 'banner': banner.get(r['event'], False)})
        elif r['step'] == 'deliver' and r.get('reason') == 'deliver.accepted' and data.get('push') is not None:
            if r['event'] not in ids:
                raise Unmappable(f'event {r["event"][:8]} sent before it was queued')
            tick_to(r)
            steps.append({'op': 'send', 'id': ids[r['event']], 'silent': bool(data['push'].get('silent'))})
            steps.append({'op': 'deliver', 'id': ids[r['event']]})
    constants = {'None': 'None', 'Panes': '{' + ', '.join(json.dumps(p) for p in panes) + '}', 'MaxEvents': str(len(ids)),
                 'LeaseTTL': '2', 'MaxClock': str(clock), 'CheckLease': 'TRUE', 'SendInactive': 'TRUE',
                 'SilentNotDrop': 'TRUE', 'ClearMayFail': 'TRUE' if lost else 'FALSE'}
    invariants = ['TypeOK', 'F1_NoBannerWhileViewing', 'F1_EventStillGoes', 'F1_AudibleAfterLeaseBound']
    if not lost:
        invariants.append('F1_AudibleWhenNotViewing')
    return steps, constants, invariants


def tab_taps_trace(bundle):
    """Steps for TraceCheck_TapTabs. App records: tap.* -> Arrive, decide.* ->
    the pane's tabs up or down (Connect / Drop) + Decide, execute.opened ->
    Open with the tab pinned by data.tab.id. A Hook route with binaryChanged
    before an event -> HookUpdate. A bundle without app records maps
    expect.taps, nothing pinned."""
    hook = bundle.get('hook') or []
    app = bundle.get('app') or []
    pane_of, changed = {}, set()
    for r in hook:
        data = r.get('data') or {}
        if r['layer'] == 'hook' and r['step'] == 'route' and r['outcome'] == 'ok' and data.get('multiplexer'):
            mux = data['multiplexer']
            pane_of[r['event']] = (mux, data.get('window') if mux == 'hc' else data.get('session'))
            if data.get('binaryChanged'):
                changed.add(r['event'])
    steps, tmux, hc, tabs = [], [], [], {}
    updates = 0

    def pane_name(mux, name):
        if mux not in ('hc', 'tmux') or not name:
            raise Unmappable('a tap on a pane that is neither hc nor tmux')
        if name not in hc + tmux:
            (hc if mux == 'hc' else tmux).append(name)
        return name

    def arrive(event, pane, src):
        nonlocal updates
        if event in changed:
            changed.discard(event)
            steps.append({'op': 'hookupdate'})
            updates += 1
        steps.append({'op': 'arrive', 'pane': pane, 'src': src})

    if not app:
        pushes = [r for r in hook if r['layer'] == 'hook' and r['step'] == 'deliver'
                  and r.get('reason') == 'deliver.accepted' and (r.get('data') or {}).get('push')]
        for tap in (bundle.get('expect') or {}).get('taps') or []:
            pane = tap.get('pane')
            if not pane or tap['push'] >= len(pushes):
                raise Unmappable('expect.taps names no pane')
            event = pushes[tap['push']]['event']
            arrive(event, pane_name(pane['multiplexer'], pane['window']), 'push')
            steps += [{'op': 'decide'}, {'op': 'open'}]
        if not steps:
            raise Unmappable('no taps')
    else:
        current = None
        for i, r in enumerate(app):
            data = r.get('data') or {}
            reason = r.get('reason') or ''
            if r['step'] == 'tap':
                if r['event'] not in pane_of:
                    raise Unmappable(f'tap on event {r["event"][:8]}: no Hook route in the bundle')
                current = pane_name(*pane_of[r['event']])
                arrive(r['event'], current, 'row' if reason == 'tap.row' else 'push')
            elif r['step'] == 'decide' and current is not None:
                front = reason.startswith('decide.front_')
                if not front and reason != 'decide.session':
                    raise Unmappable(f'{reason}: only a tab or an open is modelled')
                step = {'op': 'conn', 'pane': current, 'up': front}
                if front:
                    nxt = next((x for x in app[i + 1:] if x.get('reason') == 'execute.front'), None)
                    tab_id = (((nxt or {}).get('data') or {}).get('tab') or {}).get('id')
                    if tab_id not in tabs:
                        raise Unmappable('decide.front: the front tab is not one the trace opened')
                    step['tab'] = tabs[tab_id]
                steps += [step, {'op': 'decide', 'front': front}]
            elif reason == 'execute.opened' and current is not None:
                tab_id = (data.get('tab') or {}).get('id')
                if tab_id is None:
                    raise Unmappable('execute.opened without data.tab.id (an App before B4)')
                step = {'op': 'open', 'new': tab_id not in tabs}
                tabs.setdefault(tab_id, len(tabs) + 1)
                step['tab'] = tabs[tab_id]
                if current in hc:
                    later = next((x for x in app[i + 1:] if x['step'] in ('tap', 'connect')), None)
                    if later and later['step'] == 'connect' and (
                            later.get('reason') == 'connect.host_unreachable'
                            or (later.get('reason') == 'connect.failed'
                                and (later.get('data') or {}).get('cause') in REACHABILITY)):
                        step['resolved'] = False
                steps.append(step)
                current = None
        if not any(s['op'] == 'open' for s in steps):
            raise Unmappable('no execute.opened in the app records')
    constants = {'TmuxPanes': '{' + ', '.join(json.dumps(p) for p in tmux) + '}',
                 'HcPanes': '{' + ', '.join(json.dumps(p) for p in hc) + '}',
                 'MaxTaps': str(sum(1 for s in steps if s['op'] == 'arrive')), 'Binaries': str(updates + 1),
                 'PaneDedupe': 'TRUE', 'TmuxPaneDedupe': 'TRUE', 'HookUpdates': 'TRUE' if updates else 'FALSE'}
    return steps, constants, ['TypeOK', 'D13_OneTabPerPane']


# Our hook's input kinds as the program state they report (rex_status.go
# rexStatusCategory, the reverse direction).
AGENT_STATE = {'prompt': 'working', 'tool': 'working', 'question': 'blocked', 'permission': 'blocked',
               'stop': 'done', 'failed': 'error'}
REX_REASONS = {'rex.status': True, 'rex.status_shadowed': False, 'rex.status_repeated': False}
# Hook rex_status.go rexHookedAgents: a Rex record naming one of these apps
# belongs to the agent hook from the first record (AgentApp).
REX_AGENT_APPS = {'claude', 'codex', 'dsh', 'agy', 'antigravity', 'pi', 'omp'}


def rex_status_trace(bundle):
    """Steps for TraceCheck_RexStatus: per block (b1, b2, ... in order of
    appearance) a new state is an `advance` (it queues our hook's event in an
    agent block and Rex's note); our hook's input with a Rex block is `agent`;
    a rex record is `rex` with `sent` pinned, preceded by `repeat` when the
    block's state was already reported by Rex. A block whose Rex record names
    an agent app is an agent block from that record on, even before our
    hook's first input (Rex first: HookFirst is FALSE)."""
    hook = [r for r in bundle.get('hook') or [] if r['layer'] == 'hook']
    if not any(r['step'] == 'rex' for r in hook):
        raise Unmappable('no rex records')
    names, agents, state, pending, advances = {}, [], {}, {}, {}
    steps, repeats, hook_first = [], 0, True

    def block(raw):
        if raw not in names:
            names[raw] = f'b{len(names) + 1}'
        return names[raw]

    def reach(b, new):
        if state.get(b) != new:
            state[b] = new
            steps.append({'op': 'advance', 'b': b})
            pending[b] = pending.get(b, 0) + 1
            advances[b] = advances.get(b, 0) + 1

    for r in hook:
        data = r.get('data') or {}
        if r['step'] == 'input':
            event = data.get('event') or {}
            raw = (event.get('source') or {}).get('rexBlock')
            if not raw:
                continue
            if event.get('kind') not in AGENT_STATE:
                raise Unmappable(f'agent input kind {event.get("kind")!r} has no program state')
            b = block(raw)
            if b not in agents:
                agents.append(b)
            reach(b, AGENT_STATE[event['kind']])
            steps.append({'op': 'agent', 'b': b})
        elif r['step'] == 'rex' and r.get('reason') in REX_REASONS:
            b = block(data['block'])
            if str(data.get('app', '')).lower() in REX_AGENT_APPS and b not in agents:
                agents.append(b)
                hook_first = False
            if state.get(b) != data.get('state'):
                reach(b, data.get('state'))
            if pending.get(b, 0) > 0:
                pending[b] -= 1
            else:
                steps.append({'op': 'repeat', 'b': b})
                repeats += 1
            steps.append({'op': 'rex', 'b': b, 'sent': REX_REASONS[r['reason']]})
    constants = {
        'Blocks': '{' + ', '.join(json.dumps(v) for v in names.values()) + '}',
        'AgentBlocks': '{' + ', '.join(json.dumps(v) for v in agents) + '}',
        'Steps': str(max(advances.values())), 'MaxRepeats': str(repeats), 'MaxResubscribes': '0',
        'Owner': 'TRUE', 'TransitionsOnly': 'TRUE', 'StableIds': 'TRUE', 'HookFirst': 'TRUE' if hook_first else 'FALSE',
        'AgentApp': 'TRUE', 'MaxSessionEnds': '0',
    }
    return steps, constants, ['TypeOK', 'K1_OnePerTransition']


def tla_value(value):
    if value is None:
        return 'None'
    if isinstance(value, bool):
        return 'TRUE' if value else 'FALSE'
    if isinstance(value, int):
        return str(value)
    return json.dumps(value)


def tla_record(step):
    return '[' + ', '.join(f'{key} |-> {tla_value(value)}' for key, value in step.items()) + ']'


def module_name(bundle_path, overrides):
    base = pathlib.Path(bundle_path).stem
    if overrides:
        base += '_' + '_'.join(f'{k}_{v}' for k, v in overrides)
    return 'TC_' + re.sub(r'[^A-Za-z0-9_]', '_', base)


def render(name, module, steps, constants, invariants, overrides, extra=''):
    body = ',\n    '.join(tla_record(s) for s in steps)
    tla = (f'---- MODULE {name} ----\n'
           f'\\* Generated by tool/trace_to_tla.py; not checked in.\n'
           f'EXTENDS TraceCheck_{module}\n\n'
           f'{extra}'
           f'TheTrace == <<\n    {body}\n>>\n'
           f'====\n')
    constants = dict(constants)
    for key, value in overrides:
        if key not in constants:
            raise Unmappable(f'--set {key}: not a constant of {module}')
        constants[key] = value
    cfg = ('SPECIFICATION TraceSpec\nCONSTANTS\n'
           + (f'  Sessions <- TraceSessions\n' if 'TraceSessions' in extra else '')
           + '  Trace <- TheTrace\n'
           + ''.join(f'  {k} = {v}\n' for k, v in constants.items())
           + 'INVARIANTS ' + ' '.join(invariants) + '\n')
    return tla, cfg


def live_activity_module(bundle):
    steps, sessions, has_at = live_activity_trace(bundle)
    constants = {
        'None': 'None', 'LifecycleGuard': 'TRUE', 'AtGuard': 'TRUE' if has_at else 'FALSE', 'PrivateEvents': 'TRUE',
        'MaxEvents': str(sum(1 for s in steps if s['op'] == 'make')),
        'MaxStarts': str(sum(1 for s in steps if s['op'] == 'start')),
    }
    extra = 'TraceSessions == {' + ', '.join(json.dumps(v) for v in sessions.values()) + '}\n\n'
    return steps, constants, ['TypeOK', 'F5_LifecycleNeverTakes', 'F5_OwnerIsTurn'], extra


CONVERTERS = {
    'LiveActivity': live_activity_module,
    'Presence': lambda b: (*presence_trace(b), ''),
    'TapTabs': lambda b: (*tab_taps_trace(b), ''),
    'RexStatus': lambda b: (*rex_status_trace(b), ''),
}


def convert(bundle_path, out_dir, module='LiveActivity', overrides=()):
    bundle = json.loads(pathlib.Path(bundle_path).read_text())
    if module not in CONVERTERS:
        raise Unmappable(f'no trace mapping for {module}')
    steps, constants, invariants, extra = CONVERTERS[module](bundle)
    name = module_name(bundle_path, overrides)
    tla, cfg = render(name, module, steps, constants, invariants, overrides, extra)
    out = pathlib.Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    (out / f'{name}.tla').write_text(tla)
    (out / f'{name}.cfg').write_text(cfg)
    return name


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('bundle')
    parser.add_argument('out_dir')
    parser.add_argument('--module', default='LiveActivity')
    parser.add_argument('--set', action='append', default=[], metavar='NAME=VALUE')
    args = parser.parse_args(argv)
    overrides = [tuple(s.split('=', 1)) for s in args.set]
    try:
        print(convert(args.bundle, args.out_dir, args.module, overrides))
    except Unmappable as error:
        print(f'unmappable: {error}', file=sys.stderr)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
