import json
import pathlib
import tempfile
import unittest

import trace_to_tla

ROOT = pathlib.Path(__file__).resolve().parent.parent
REPLAY = ROOT / 'fixtures/replay'
HOST = 'aaaaaaaaaaaa'
OTHER = 'bbbbbbbbbbbb'
S1 = '1' * 32
S2 = '2' * 32


def record(layer, step, event, session=None, reason=None, **data):
    r = {'v': 1, 'at': '2026-11-26T00:00:00Z', 'layer': layer, 'event': event, 'step': step, 'outcome': 'ok'}
    if session:
        r['session'] = session
    if reason:
        r['reason'] = reason
    if data:
        r['data'] = data
    return r


def deliver(event, session, category, host=HOST, at=None, code='accepted'):
    push = {'category': category, 'details': {'category': category, 'session': session}}
    data = {'host': host, 'code': code, 'push': push}
    if at is not None:
        data['at'] = at
    return record('hook', 'deliver', event, session, 'deliver.accepted', **data)


def bundle(hook, live, pairing='plain', pairings=None):
    pairings = pairings or [{'host': HOST, 'pairing': pairing}]
    return {'v': 1, 'world': {'pairings': pairings, 'app': {'hosts': [HOST], 'liveActivity': HOST}},
            'hook': hook, 'scenario': {'inputs': [r for r in hook if r['step'] == 'input']},
            'expect': {'liveActivity': live}}


class LiveActivityTraceTest(unittest.TestCase):
    def test_steps_follow_the_records_and_pin_what_the_activity_shows(self):
        b = bundle([
            record('hook', 'input', 'e1', S1),
            deliver('e1', S1, 'task_started', at=10),
            record('relay', 'accept', 'e1', S1, host=HOST, status=202),
            record('hook', 'input', 'e2', S2),
            deliver('e2', S2, 'session_started', at=20),
            record('relay', 'accept', 'e2', S2, host=HOST, status=202),
        ], [{'input': 0, 'shows': 0}, {'input': 1, 'shows': 0}])
        steps, sessions, has_at = trace_to_tla.live_activity_trace(b)
        self.assertEqual(steps, [
            {'op': 'start'},
            {'op': 'make', 'session': 's1', 'cat': 'task_started'},
            {'op': 'intake', 'id': 1, 'older': False},
            {'op': 'shows', 'at': 1},
            {'op': 'make', 'session': 's2', 'cat': 'session_started'},
            {'op': 'intake', 'id': 2, 'older': False},
            {'op': 'shows', 'at': 1},
        ])
        self.assertEqual(sessions, {S1: 's1', S2: 's2'})
        self.assertTrue(has_at)

    def test_relay_older_event_duplicates_and_other_hosts(self):
        b = bundle([
            record('hook', 'input', 'e1', S1),
            deliver('e1', S1, 'question', at=10, code='http_503'),
            record('relay', 'refuse', 'e1', S1, 'relay.unavailable', host=HOST),
            record('hook', 'input', 'e2', S1),
            deliver('e2', S1, 'task_complete', at=20),
            record('relay', 'accept', 'e2', S1, host=HOST),
            deliver('e2', S1, 'task_complete', host=OTHER, at=20),
            record('relay', 'accept', 'e2', S1, host=OTHER),
            deliver('e1', S1, 'question', at=10),
            record('relay', 'accept', 'e1', S1, 'relay.live_older_event', host=HOST, live='older_event'),
            deliver('e1', S1, 'question', at=10),
            record('relay', 'accept', 'e1', S1, host=HOST, duplicate=True),
        ], [{'input': 1, 'shows': 1}], pairings=[{'host': HOST, 'pairing': 'plain'}, {'host': OTHER, 'pairing': 'plain'}])
        steps, _, _ = trace_to_tla.live_activity_trace(b)
        self.assertEqual([s for s in steps if s['op'] == 'intake'],
                         [{'op': 'intake', 'id': 2, 'older': False}, {'op': 'intake', 'id': 1, 'older': True}])
        self.assertEqual(steps[-1], {'op': 'shows', 'at': 2})

    def test_private_pairing_has_no_session_and_old_hooks_have_no_at(self):
        b = bundle([
            record('hook', 'input', 'e1', S1),
            deliver('e1', S1, 'session_ended'),
        ], [{'input': 0, 'shows': None}], pairing='private')
        steps, sessions, has_at = trace_to_tla.live_activity_trace(b)
        self.assertEqual(steps[1], {'op': 'make', 'session': None, 'cat': 'session_ended'})
        self.assertEqual(steps[2], {'op': 'intake', 'id': 1})
        self.assertEqual(steps[3], {'op': 'shows', 'at': -1})
        self.assertEqual(sessions, {})
        self.assertFalse(has_at)

    def test_unmappable_bundles_say_why(self):
        no_follow = bundle([record('hook', 'input', 'e1', S1)], [{'input': 0, 'shows': None}])
        no_follow['world']['app'] = {}
        with self.assertRaisesRegex(trace_to_tla.Unmappable, 'no followed host'):
            trace_to_tla.live_activity_trace(no_follow)
        ambiguous = bundle([record('hook', 'input', 'e1', S1), deliver('e1', S1, 'question', host='example-host')],
                           [{'input': 0, 'shows': 0}],
                           pairings=[{'host': HOST, 'pairing': 'plain'}, {'host': OTHER, 'pairing': 'plain'}])
        with self.assertRaisesRegex(trace_to_tla.Unmappable, 'names no trace host'):
            trace_to_tla.live_activity_trace(ambiguous)

    def test_categories_map_to_turns_or_lifecycle(self):
        self.assertEqual(trace_to_tla.model_category('approval_required'), 'question')
        self.assertEqual(trace_to_tla.model_category('tool_running'), 'task_started')
        self.assertEqual(trace_to_tla.model_category('task_failed'), 'task_complete')
        self.assertEqual(trace_to_tla.model_category('session_started'), 'session_started')

    def test_fixture_converts_to_a_module_and_config(self):
        with tempfile.TemporaryDirectory() as out:
            name = trace_to_tla.convert(REPLAY / 'gen-0005-session-started-takes-live-activity.json', out,
                                        overrides=[('LifecycleGuard', 'FALSE')])
            self.assertEqual(name, 'TC_gen_0005_session_started_takes_live_activity_LifecycleGuard_FALSE')
            tla = (pathlib.Path(out) / f'{name}.tla').read_text()
            cfg = (pathlib.Path(out) / f'{name}.cfg').read_text()
        self.assertIn(f'---- MODULE {name} ----', tla)
        self.assertIn('EXTENDS TraceCheck_LiveActivity', tla)
        self.assertIn('[op |-> "make", session |-> "s2", cat |-> "session_started"]', tla)
        self.assertIn('LifecycleGuard = FALSE', cfg)
        self.assertIn('AtGuard = FALSE', cfg)  # gen-v1 records carry no data.at
        self.assertIn('MaxEvents = 2', cfg)
        with self.assertRaisesRegex(trace_to_tla.Unmappable, 'not a constant'):
            trace_to_tla.convert(REPLAY / 'gen-0005-session-started-takes-live-activity.json', out,
                                 overrides=[('Nope', 'TRUE')])


    def test_relay_live_took_kept_pins_every_intake(self):
        b = bundle([
            record('hook', 'input', 'e1', S1),
            deliver('e1', S1, 'task_started', at=10),
            record('relay', 'accept', 'e1', S1, host=HOST, live='took'),
            record('hook', 'input', 'e2', S2),
            deliver('e2', S2, 'session_started', at=20),
            record('relay', 'accept', 'e2', S2, host=HOST, live='kept'),
            record('hook', 'input', 'e3', S2),
            deliver('e3', S2, 'question', at=30),
            record('relay', 'accept', 'e3', S2, host=HOST),
        ], [{'input': 2, 'shows': 2}])
        steps, _, _ = trace_to_tla.live_activity_trace(b)
        self.assertEqual([s for s in steps if s['op'] == 'intake'], [
            {'op': 'intake', 'id': 1, 'live': 'took'},
            {'op': 'intake', 'id': 2, 'live': 'kept'},
            {'op': 'intake', 'id': 3, 'live': 'none'},
        ])

    def test_a_lost_answer_the_relay_took_is_an_intake_at_that_send(self):
        b = bundle([
            record('hook', 'input', 'e1', S1),
            deliver('e1', S1, 'task_started', at=10, host=OTHER),
            record('relay', 'accept', 'e1', S1, host=OTHER),
            deliver('e1', S1, 'task_started', at=10, code='network_unavailable'),
            record('hook', 'input', 'e2', S2),
            deliver('e2', S2, 'question', at=20),
            record('relay', 'accept', 'e2', S2, host=HOST, live='took'),
            deliver('e1', S1, 'task_started', at=10),
            record('relay', 'accept', 'e1', S1, host=HOST, duplicate=True),
        ], [{'input': 0, 'shows': 0}, {'input': 1, 'shows': 1}],
           pairings=[{'host': HOST, 'pairing': 'plain'}, {'host': OTHER, 'pairing': 'plain'}])
        steps, _, _ = trace_to_tla.live_activity_trace(b)
        self.assertEqual(steps[:5], [
            {'op': 'start'},
            {'op': 'make', 'session': 's1', 'cat': 'task_started'},
            {'op': 'intake', 'id': 1},
            {'op': 'shows', 'at': 1},
            {'op': 'make', 'session': 's2', 'cat': 'question'},
        ])


def at(seconds):
    return f'2026-11-26T00:00:{seconds:02d}Z'


def timed(seconds, *args, **kwargs):
    r = record(*args, **kwargs)
    r['at'] = at(seconds)
    return r


class PresenceTraceTest(unittest.TestCase):
    def event(self, seconds, event, visibility, silent):
        return [
            timed(seconds, 'hook', 'decision', event, S1, visibility=visibility),
            timed(seconds, 'hook', 'route', event, S1, multiplexer='hc', window='t7'),
            timed(seconds, 'hook', 'deliver', event, S1, 'deliver.queued', destinations=1),
            timed(seconds, 'hook', 'deliver', event, S1, 'deliver.accepted', code='accepted', push={'silent': silent}),
        ]

    def test_viewed_then_left(self):
        hook = (self.event(0, 'e1', 'silent', True)
                + [timed(5, 'hook', 'presence', 'in-1', None, 'presence.active', kind='hc', pane='t7', expires=1)]
                + self.event(15, 'e2', 'banner', True)
                + [timed(20, 'hook', 'presence', 'in-2', None, 'presence.inactive', kind='hc', pane='t7', cleared=True)]
                + self.event(25, 'e3', 'banner', False))
        steps, constants, invariants = trace_to_tla.presence_trace({'hook': hook})
        self.assertEqual([s['op'] for s in steps], [
            'make', 'send', 'deliver', 'show', 'register', 'tick', 'make', 'send', 'deliver',
            'tick', 'leave', 'make', 'send', 'deliver'])
        self.assertEqual(steps[7], {'op': 'send', 'id': 2, 'silent': True})
        self.assertEqual(steps[10], {'op': 'leave', 'cleared': True})
        self.assertEqual(constants['ClearMayFail'], 'FALSE')
        self.assertIn('F1_AudibleWhenNotViewing', invariants)

    def test_an_expired_lease_without_a_leave_is_a_lost_active_false(self):
        hook = ([timed(0, 'hook', 'presence', 'in-1', None, 'presence.active', kind='hc', pane='t7', expires=1)]
                + [timed(30, 'hook', 'presence', 'in-2', None, 'presence.expired', kind='hc', pane='t7')])
        steps, constants, invariants = trace_to_tla.presence_trace({'hook': hook})
        self.assertEqual([s['op'] for s in steps], ['show', 'register', 'leave', 'tick', 'tick', 'tick', 'expired'])
        self.assertEqual(constants['ClearMayFail'], 'TRUE')
        self.assertNotIn('F1_AudibleWhenNotViewing', invariants)

    def test_tmux_leases_name_no_pane(self):
        hook = [timed(0, 'hook', 'presence', 'in-1', None, 'presence.active', kind='tmux', expires=1)]
        with self.assertRaisesRegex(trace_to_tla.Unmappable, 'tmux'):
            trace_to_tla.presence_trace({'hook': hook})


class TapTabsTraceTest(unittest.TestCase):
    def test_app_records_pin_the_tab(self):
        hook = [
            record('hook', 'route', 'e1', S1, multiplexer='hc', window='t7'),
            record('hook', 'route', 'e2', S1, multiplexer='hc', window='t7', binaryChanged=True),
        ]
        app = [
            record('app', 'tap', 'e1', S1, 'tap.notification'),
            record('app', 'decide', 'e1', S1, 'decide.session'),
            record('app', 'execute', 'e1', S1, 'execute.opened', tab={'id': 7}),
            record('app', 'connect', 'e1', S1, 'connect.failed', cause='socket'),
            record('app', 'tap', 'e2', S1, 'tap.row'),
            record('app', 'decide', 'e2', S1, 'decide.front_route'),
            record('app', 'execute', 'e2', S1, 'execute.front', tab={'id': 7}),
        ]
        steps, constants, _ = trace_to_tla.tab_taps_trace({'hook': hook, 'app': app})
        self.assertEqual(steps, [
            {'op': 'arrive', 'pane': 't7', 'src': 'push'},
            {'op': 'conn', 'pane': 't7', 'up': False},
            {'op': 'decide', 'front': False},
            {'op': 'open', 'new': True, 'tab': 1, 'resolved': False},
            {'op': 'hookupdate'},
            {'op': 'arrive', 'pane': 't7', 'src': 'row'},
            {'op': 'conn', 'pane': 't7', 'up': True, 'tab': 1},
            {'op': 'decide', 'front': True},
        ])
        self.assertEqual((constants['HcPanes'], constants['Binaries'], constants['HookUpdates']), ('{"t7"}', '2', 'TRUE'))

    def test_an_app_before_b4_is_unmappable(self):
        hook = [record('hook', 'route', 'e1', S1, multiplexer='hc', window='t7')]
        app = [record('app', 'tap', 'e1', S1, 'tap.notification'), record('app', 'decide', 'e1', S1, 'decide.session'),
               record('app', 'execute', 'e1', S1, 'execute.opened', tab={'mux': 'hc', 'name': 't7'})]
        with self.assertRaisesRegex(trace_to_tla.Unmappable, 'tab.id'):
            trace_to_tla.tab_taps_trace({'hook': hook, 'app': app})

    def test_a_hook_export_maps_expect_taps_unpinned(self):
        steps, _, _ = trace_to_tla.tab_taps_trace(json.loads((REPLAY / 'tf172-claude-question-in-subfolder.json').read_text()))
        self.assertEqual(steps, [{'op': 'arrive', 'pane': 't7', 'src': 'push'}, {'op': 'decide'}, {'op': 'open'}])



class RexStatusTraceTest(unittest.TestCase):
    A = 'block:01a21754-37a9-79c4-b09f-30768f8bed90'
    B = 'block:01a21768-b16c-78d1-a48c-82fbd15db25d'

    def agent(self, event, kind):
        r = record('hook', 'input', event, S1)
        r['data'] = {'event': {'kind': kind, 'mux': 'rex', 'source': {'rexBlock': self.A}}}
        return r

    def rex(self, event, block, state, reason, app='cargo'):
        r = record('hook', 'rex', event, None, reason, block=block, state=state, id='', app=app)
        if reason != 'rex.status':
            r['outcome'] = 'skip'
        return r

    def test_agent_and_rex_sources_map_to_transitions(self):
        hook = [self.agent('e1', 'prompt'), self.rex('in-1', self.A, 'working', 'rex.status_shadowed'),
                self.rex('e2', self.B, 'working', 'rex.status'), self.rex('e3', self.B, 'blocked', 'rex.status'),
                self.rex('in-2', self.B, 'blocked', 'rex.status_repeated'), self.agent('e4', 'question'),
                self.rex('in-3', self.A, 'blocked', 'rex.status_shadowed')]
        steps, constants, invariants = trace_to_tla.rex_status_trace({'hook': hook})
        self.assertEqual(steps, [
            {'op': 'advance', 'b': 'b1'}, {'op': 'agent', 'b': 'b1'}, {'op': 'rex', 'b': 'b1', 'sent': False},
            {'op': 'advance', 'b': 'b2'}, {'op': 'rex', 'b': 'b2', 'sent': True},
            {'op': 'advance', 'b': 'b2'}, {'op': 'rex', 'b': 'b2', 'sent': True},
            {'op': 'repeat', 'b': 'b2'}, {'op': 'rex', 'b': 'b2', 'sent': False},
            {'op': 'advance', 'b': 'b1'}, {'op': 'agent', 'b': 'b1'}, {'op': 'rex', 'b': 'b1', 'sent': False}])
        self.assertEqual(constants['Blocks'], '{"b1", "b2"}')
        self.assertEqual(constants['AgentBlocks'], '{"b1"}')
        self.assertEqual(constants['Steps'], '2')
        self.assertEqual(constants['MaxRepeats'], '1')
        self.assertEqual(constants['HookFirst'], 'TRUE')
        self.assertEqual(constants['AgentApp'], 'TRUE')
        self.assertIn('K1_OnePerTransition', invariants)

    def test_an_agent_app_record_before_our_hook_marks_the_block_an_agent_block(self):
        hook = [self.rex('in-1', self.A, 'working', 'rex.status_shadowed', app='claude'), self.agent('e1', 'prompt'),
                self.agent('e2', 'question'), self.rex('in-2', self.A, 'blocked', 'rex.status_shadowed', app='Claude')]
        steps, constants, _ = trace_to_tla.rex_status_trace({'hook': hook})
        self.assertEqual(steps, [
            {'op': 'advance', 'b': 'b1'}, {'op': 'rex', 'b': 'b1', 'sent': False}, {'op': 'agent', 'b': 'b1'},
            {'op': 'advance', 'b': 'b1'}, {'op': 'agent', 'b': 'b1'}, {'op': 'rex', 'b': 'b1', 'sent': False}])
        self.assertEqual(constants['AgentBlocks'], '{"b1"}')
        self.assertEqual(constants['HookFirst'], 'FALSE')

    def test_a_bundle_without_rex_records_is_unmappable(self):
        with self.assertRaises(trace_to_tla.Unmappable):
            trace_to_tla.rex_status_trace({'hook': [self.agent('e1', 'prompt')]})


if __name__ == '__main__':
    unittest.main()
