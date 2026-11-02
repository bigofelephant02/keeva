#!/usr/bin/env python3
"""Query all public hosted packages in the desktop lock against OSV (needs PyYAML).

SDK packages are inventoried but require a separate SDK/engine security review.
No resolution, package upgrade, advisory suppression, or build is performed.
"""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import re
import urllib.request

import yaml

ROOT = Path(__file__).resolve().parents[1]
ENDPOINT = 'https://api.osv.dev/v1/querybatch'


class UniqueLoader(yaml.SafeLoader):
    def construct_mapping(self, node, deep=False):
        keys = [self.construct_object(key, deep=deep) for key, _ in node.value]
        if len(keys) != len(set(keys)):
            raise ValueError('Duplicate YAML key obscures dependency inventory')
        return super().construct_mapping(node, deep=deep)


def inventory(lock, pubspec):
    value = yaml.load(lock, Loader=UniqueLoader)
    spec = yaml.load(pubspec, Loader=UniqueLoader)
    if not isinstance(spec, dict) or spec.get('ignored_advisories'):
        raise ValueError('Advisory suppression is not accepted by this audit')
    if not isinstance(value, dict) or not isinstance(value.get('packages'), dict):
        raise ValueError('Missing package inventory')
    hosted, sdk = [], []
    for name, row in sorted(value['packages'].items()):
        if not isinstance(name, str) or not re.fullmatch(r'[a-z][a-z0-9_]*', name):
            raise ValueError('Invalid package name')
        if not isinstance(row, dict) or not isinstance(row.get('version'), str) or not row['version']:
            raise ValueError('Missing locked version')
        entry = {'name': name, 'version': row['version'], 'dependency': row.get('dependency')}
        if row.get('source') == 'sdk' and row.get('description') == 'flutter':
            sdk.append(entry)
        elif row.get('source') == 'hosted':
            description = row.get('description')
            if (not isinstance(description, dict) or description.get('name') != name
                    or description.get('url') not in ('https://pub.dev', 'https://pub.flutter-io.cn')
                    or not re.fullmatch(r'[0-9a-f]{64}', str(description.get('sha256', '')))):
                raise ValueError('Unrecognized public package identity or archive hash')
            entry.update(archive_sha256=description['sha256'], registry=description['url'])
            hosted.append(entry)
        else:
            raise ValueError('Uncovered package source; audit cannot claim full hosted coverage')
    if not hosted:
        raise ValueError('No hosted packages were found')
    return hosted, sdk


def query_all(packages, query):
    pending = [(index, {'package': {'ecosystem': 'Pub', 'name': row['name']},
                        'version': row['version']}) for index, row in enumerate(packages)]
    findings = [set() for _ in packages]
    tokens = [set() for _ in packages]
    for _ in range(100):
        response = query({'queries': [row for _, row in pending]})
        if (not isinstance(response, dict) or not isinstance(response.get('results'), list)
                or len(response['results']) != len(pending)):
            raise ValueError('OSV result count does not cover every requested package')
        next_queries = []
        for (index, request), result in zip(pending, response['results']):
            if not isinstance(result, dict) or set(result) - {'vulns', 'next_page_token'}:
                raise ValueError('Invalid OSV result')
            vulns = result.get('vulns', [])
            if not isinstance(vulns, list):
                raise ValueError('Invalid OSV vulnerability list')
            for vuln in vulns:
                if (not isinstance(vuln, dict) or not isinstance(vuln.get('id'), str)
                        or not vuln['id'] or not isinstance(vuln.get('modified'), str)):
                    raise ValueError('Invalid OSV advisory identity')
                findings[index].add(vuln['id'])
            token = result.get('next_page_token', '')
            if not isinstance(token, str):
                raise ValueError('Invalid OSV pagination')
            if token:
                if token in tokens[index]:
                    raise ValueError('Repeated OSV page token; coverage incomplete')
                tokens[index].add(token)
                next_queries.append((index, {**request, 'page_token': token}))
        if not next_queries:
            return [{**row, 'advisories': sorted(ids)} for row, ids in zip(packages, findings)]
        pending = next_queries
    raise ValueError('OSV pagination limit exceeded; coverage incomplete')


def run(root, output, transport=None):
    output.mkdir(parents=True, exist_ok=True)
    summary = output / 'summary.json'
    summary.unlink(missing_ok=True)
    paths = [root / 'apps/desktop/pubspec.lock', root / 'apps/desktop/pubspec.yaml', root / '.fvmrc']
    originals = [path.read_bytes() for path in paths]
    hosted, sdk = inventory(originals[0], originals[1])
    page = 0

    def request(payload):
        nonlocal page
        page += 1
        encoded = json.dumps(payload, sort_keys=True).encode()
        (output / f'request-{page}.json').write_bytes(encoded)
        if transport is None:
            req = urllib.request.Request(ENDPOINT, data=encoded,
                                         headers={'Content-Type': 'application/json'})
            with urllib.request.urlopen(req, timeout=30) as response:
                if response.status != 200 or response.geturl() != ENDPOINT:
                    raise ValueError('OSV did not return HTTP 200')
                raw = response.read(8 * 1024 * 1024 + 1)
            if len(raw) > 8 * 1024 * 1024:
                raise ValueError('OSV response exceeded audit bound')
            (output / f'response-{page}.json').write_bytes(raw)
            return json.loads(raw)
        response = transport(payload)
        (output / f'response-{page}.json').write_text(json.dumps(response))
        return response

    checked = query_all(hosted, request)
    if any(path.read_bytes() != before for path, before in zip(paths, originals)):
        raise ValueError('Dependency input changed during audit')
    report = {
        'endpoint': ENDPOINT,
        'checked_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'input_sha256': {str(path.relative_to(root)): hashlib.sha256(raw).hexdigest()
                         for path, raw in zip(paths, originals)},
        'flutter_pin': json.loads(originals[2])['flutter'],
        'hosted_count': len(checked), 'hosted': checked,
        'sdk_packages_not_covered': sdk, 'query_pages': page,
        'advisory_count': sum(len(row['advisories']) for row in checked),
        'scope': 'Known OSV Pub advisories only; not SDK/engine, native libraries, or unknown vulnerabilities',
    }
    report['passed'] = report['advisory_count'] == 0
    summary.write_text(json.dumps(report, indent=2) + '\n')
    return report


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'target/security-audit/dart')
    args = parser.parse_args()
    result = run(ROOT, args.output)
    print(json.dumps({key: result[key] for key in ('passed', 'hosted_count', 'advisory_count', 'query_pages')}))
    raise SystemExit(0 if result['passed'] else 1)
