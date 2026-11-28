#!/usr/bin/env python3
"""PiP spike helpers for the Mac that runs Notchy (throwaway branch, never merged).

They speak to Notchy the way Claude Code's hook does, through its socket, so the phone gets exactly
what a real session would send it. Nothing runs: the "command" of the test approval is only a label,
and whatever the phone answers comes back here and is printed.

  spike-mac.py approval                  a test permission request (Mac island + phone); prints the answer
  spike-mac.py session --minutes 90      a fake agent "pip-spike" that takes one step a minute, so the
                                         phone's ticker and Live Activity have something to follow
"""
import argparse
import datetime
import json
import os
import socket
import sys
import time

SOCK = os.path.expanduser('~/Library/Application Support/Notchy/nb.sock')


def stamp():
    return datetime.datetime.now().strftime('%H:%M:%S')


def send(payload, wait=0.0):
    """One JSON line to Notchy. With wait > 0, hold the socket for up to that many seconds and
    return the first line Notchy writes back (a permission decision)."""
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(5)
    s.connect(SOCK)
    s.sendall((json.dumps(payload) + '\n').encode())
    if wait <= 0:
        try:
            s.recv(4096)
        except OSError:
            pass
        s.close()
        return None
    s.settimeout(wait)
    buf = b''
    try:
        while b'\n' not in buf:
            chunk = s.recv(4096)
            if not chunk:
                break
            buf += chunk
    except socket.timeout:
        pass
    s.close()
    return buf.decode(errors='replace').strip()


def approval(args):
    sid = f'pip-spike-{int(time.time())}'
    label = f"echo 'Notchy PiP spike test {stamp()}'"
    print(f'{stamp()} sending a test approval: {label}')
    print('         (on the phone: a notification if Notchy is in the background; Deny or Allow it there)')
    started = time.time()
    answer = send({
        'hook_event_name': 'PermissionRequest',
        'session_id': sid,
        'cwd': '/tmp/pip-spike',
        'term_program': 'vscode',
        'tool_name': 'Bash',
        'tool_input': {'command': label},
    }, wait=args.timeout)
    took = int(time.time() - started)
    if answer:
        print(f'{stamp()} answered after {took} s: {answer}')
    else:
        print(f'{stamp()} no answer after {took} s; closing (the card on the Mac goes away)')
    # End the fake turn so the Claude pill does not stay on "pip-spike".
    send({'hook_event_name': 'Stop', 'session_id': sid, 'cwd': '/tmp/pip-spike', 'term_program': 'vscode',
          'last_assistant_message': 'PiP spike test approval done.'})


def session(args):
    sid = f'pip-spike-{int(time.time())}'
    base = {'session_id': sid, 'cwd': '/tmp/pip-spike', 'coucou_agent': 'pip-spike'}
    send({**base, 'hook_event_name': 'SessionStart'})
    send({**base, 'hook_event_name': 'UserPromptSubmit', 'prompt': 'PiP spike: one step a minute'})
    print(f'{stamp()} fake agent "pip-spike" started; a step every {args.every} s for {args.minutes} min (Ctrl-C to stop)')
    end = time.time() + args.minutes * 60
    n = 0
    try:
        while time.time() < end:
            n += 1
            send({**base, 'hook_event_name': 'PreToolUse', 'tool_name': 'Bash',
                  'tool_input': {'command': f'step {n} at {stamp()}'}})
            print(f'{stamp()} step {n}', flush=True)
            time.sleep(args.every)
    except KeyboardInterrupt:
        print()
    send({**base, 'hook_event_name': 'Stop', 'last_assistant_message': f'PiP spike: {n} steps, last at {stamp()}.'})
    print(f'{stamp()} stopped after {n} steps')


def main():
    if not os.path.exists(SOCK):
        sys.exit(f'No Notchy socket at {SOCK}: is Notchy running?')
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest='cmd', required=True)
    a = sub.add_parser('approval')
    a.add_argument('--timeout', type=float, default=125)
    a.set_defaults(run=approval)
    s = sub.add_parser('session')
    s.add_argument('--minutes', type=float, default=90)
    s.add_argument('--every', type=float, default=60)
    s.set_defaults(run=session)
    args = p.parse_args()
    args.run(args)


if __name__ == '__main__':
    main()
