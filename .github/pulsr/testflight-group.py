#!/usr/bin/env python3
"""Best effort: put the team's users into the TestFlight group and the uploaded build into that group.

Logs are public: print IDs and counts only, never emails, names or tokens.
"""
import base64
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

API = 'https://api.appstoreconnect.apple.com/v1/'


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode()


def der_to_raw(signature):
    """ECDSA DER signature (openssl) to the raw r||s form JWS ES256 expects."""
    if signature[0] != 0x30:
        raise ValueError('Not a DER signature')
    offset = 3 if signature[1] & 0x80 else 2
    raw = b''
    for _ in range(2):
        if signature[offset] != 0x02:
            raise ValueError('Not a DER integer')
        length = signature[offset + 1]
        value = signature[offset + 2:offset + 2 + length].lstrip(b'\0')
        raw += value.rjust(32, b'\0')
        offset += 2 + length
    return raw


def token(key_id, issuer, key_path, now=None):
    now = int(now or time.time())
    header = b64url(json.dumps({'alg': 'ES256', 'kid': key_id, 'typ': 'JWT'}).encode())
    claims = b64url(json.dumps({'iss': issuer, 'iat': now, 'exp': now + 1200,
                                'aud': 'appstoreconnect-v1'}).encode())
    message = f'{header}.{claims}'.encode()
    signature = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', str(key_path)],
                               input=message, capture_output=True, check=True).stdout
    return f'{header}.{claims}.{b64url(der_to_raw(signature))}'


class Client:
    def __init__(self, key_id, issuer, key_path):
        self.credentials = (key_id, issuer, key_path)

    def request(self, path, method='GET', body=None):
        request = urllib.request.Request(
            API + path, method=method, data=json.dumps(body).encode() if body is not None else None,
            headers={'Authorization': f'Bearer {token(*self.credentials)}',
                     'Content-Type': 'application/json'})
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                raw = response.read()
        except urllib.error.HTTPError as error:
            raise RuntimeError(f'{method} {path.split("?")[0]}: HTTP {error.code}') from None
        return json.loads(raw) if raw else None


def query(path, **params):
    return f'{path}?{urllib.parse.urlencode(params)}'


def wait_for_build(client, app_id, version, build_number, timeout, interval=30):
    deadline = time.monotonic() + timeout
    while True:
        builds = client.request(query('builds', **{
            'filter[app]': app_id, 'filter[version]': build_number,
            'filter[preReleaseVersion.version]': version, 'fields[builds]': 'processingState'}))['data']
        state = builds[0]['attributes']['processingState'] if builds else 'NOT_FOUND'
        print(f'Build {version} ({build_number}): {state}')
        if state == 'VALID':
            return builds[0]['id']
        if state in ('FAILED', 'INVALID'):
            raise RuntimeError(f'App Store Connect rejected the build: {state}')
        if time.monotonic() > deadline:
            raise RuntimeError('Build not processed in time; add it to the group in App Store Connect')
        time.sleep(interval)


def find_group(client, app_id, name):
    groups = client.request(query('betaGroups', **{'filter[app]': app_id, 'filter[name]': name}))['data']
    if not groups:
        raise RuntimeError(f'No TestFlight group named {name!r}')
    return groups[0]


def gets_every_build(group):
    return bool(group['attributes'].get('isInternalGroup') and group['attributes'].get('hasAccessToAllBuilds'))


def add_build(client, group, build_id):
    client.request(f'betaGroups/{group["id"]}/relationships/builds', 'POST',
                   {'data': [{'type': 'builds', 'id': build_id}]})
    print('Added the build to the group')


def add_team_testers(client, app_id, group_id):
    users = client.request(query('users', **{'fields[users]': 'username,firstName,lastName', 'limit': 50}))['data']
    members = client.request(query(f'betaGroups/{group_id}/betaTesters', **{'fields[betaTesters]': 'email', 'limit': 200}))['data']
    present = {(tester['attributes'].get('email') or '').lower() for tester in members}
    added = 0
    for user in users:
        email = user['attributes']['username']
        if email.lower() in present:
            continue
        existing = client.request(query('betaTesters', **{'filter[email]': email, 'filter[apps]': app_id}))['data']
        if existing:
            client.request(f'betaGroups/{group_id}/relationships/betaTesters', 'POST',
                           {'data': [{'type': 'betaTesters', 'id': existing[0]['id']}]})
        else:
            client.request('betaTesters', 'POST', {'data': {
                'type': 'betaTesters',
                'attributes': {'email': email, 'firstName': user['attributes'].get('firstName') or '',
                               'lastName': user['attributes'].get('lastName') or ''},
                'relationships': {'betaGroups': {'data': [{'type': 'betaGroups', 'id': group_id}]}}}})
        added += 1
    print(f'Team users: {len(users)}, already testers: {len(users) - added}, added: {added}')


def main():
    config = json.loads(os.environ['APP_CONFIG'])
    key_id, issuer = os.environ['ASC_KEY_ID'], os.environ['ASC_ISSUER_ID']
    with tempfile.TemporaryDirectory() as tmp:
        key_path = Path(tmp) / 'key.p8'
        key_path.touch(mode=0o600)
        key_path.write_bytes(base64.b64decode(os.environ['ASC_PRIVATE_KEY_BASE64'], validate=True))
        client = Client(key_id, issuer, key_path)
        group = find_group(client, config['asc_app_id'], config['testflight_group'])
        add_team_testers(client, config['asc_app_id'], group['id'])
        if gets_every_build(group):
            print('Group gets every build automatically; not waiting for processing')
            return
        build_id = wait_for_build(client, config['asc_app_id'], os.environ['MARKETING_VERSION'],
                                  os.environ['BUILD_NUMBER'], int(os.getenv('PROCESSING_TIMEOUT', '1800')))
        add_build(client, group, build_id)


if __name__ == '__main__':
    main()
