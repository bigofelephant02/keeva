import json
from pathlib import Path
import tempfile
import unittest

from verify_dart_dependency_audit import inventory, query_all, run

LOCK = '''packages:
  example:
    dependency: "direct main"
    description:
      name: example
      sha256: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      url: "https://pub.dev"
    source: hosted
    version: "1.2.3"
  flutter:
    dependency: "direct main"
    description: flutter
    source: sdk
    version: "0.0.0"
'''


class AuditTests(unittest.TestCase):
    def test_all_sources_must_be_covered_or_explicit_sdk(self):
        hosted, sdk = inventory(LOCK, 'name: synthetic\n')
        self.assertEqual([row['name'] for row in hosted], ['example'])
        self.assertEqual([row['name'] for row in sdk], ['flutter'])
        for bad in (LOCK.replace('source: hosted', 'source: git'),
                    LOCK.replace('https://pub.dev', 'https://private.invalid'),
                    LOCK.replace('name: example', 'name: other'),
                    LOCK.replace('version: "1.2.3"', 'version: null')):
            with self.assertRaises(ValueError):
                inventory(bad, 'name: synthetic\n')

    def test_duplicate_packages_and_ignored_advisories_rejected(self):
        with self.assertRaises(ValueError):
            inventory(LOCK + 'packages: {}\n', 'name: synthetic\n')
        with self.assertRaises(ValueError):
            inventory(LOCK, 'name: synthetic\nignored_advisories: [GHSA-example]\n')

    def test_pagination_covers_only_pending_queries_and_preserves_finding(self):
        packages = [{'name': 'first', 'version': '1'}, {'name': 'second', 'version': '2'}]
        requests = []

        def query(payload):
            requests.append(payload)
            if len(requests) == 1:
                return {'results': [{}, {'next_page_token': 'next'}]}
            self.assertEqual(len(payload['queries']), 1)
            self.assertEqual(payload['queries'][0]['package']['name'], 'second')
            self.assertEqual(payload['queries'][0]['page_token'], 'next')
            return {'results': [{'vulns': [{'id': 'GHSA-synthetic', 'modified': '2026-11-02T00:00:00Z'}]}]}

        checked = query_all(packages, query)
        self.assertEqual(checked[0]['advisories'], [])
        self.assertEqual(checked[1]['advisories'], ['GHSA-synthetic'])

    def test_missing_malformed_and_repeated_pages_cannot_pass(self):
        packages = [{'name': 'example', 'version': '1'}]
        for response in ({}, {'results': []}, {'results': [None]},
                         {'results': [{'vulns': None}]},
                         {'results': [{'error': 'synthetic error'}]},
                         {'results': [{'vulns': [{'id': 'GHSA-synthetic'}]}]},
                         {'results': [{'next_page_token': 'repeated'}]}):
            with self.assertRaises(ValueError):
                query_all(packages, lambda _: response)

    def test_known_advisory_is_failure_without_ignoring_severity(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'apps/desktop').mkdir(parents=True)
            (root / 'apps/desktop/pubspec.lock').write_text(LOCK)
            (root / 'apps/desktop/pubspec.yaml').write_text('name: synthetic\n')
            (root / '.fvmrc').write_text('{"flutter":"synthetic"}')
            report = run(root, root / 'output', lambda _: {'results': [{'vulns': [
                {'id': 'GHSA-synthetic', 'modified': '2026-11-02T00:00:00Z'}]}]})
            self.assertFalse(report['passed'])
            self.assertEqual(report['advisory_count'], 1)

    def test_network_failure_or_changed_lock_clears_previous_green(self):
        for mutate in (False, True):
            with self.subTest(mutate=mutate), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / 'apps/desktop').mkdir(parents=True)
                lock = root / 'apps/desktop/pubspec.lock'
                lock.write_text(LOCK)
                (root / 'apps/desktop/pubspec.yaml').write_text('name: synthetic\n')
                (root / '.fvmrc').write_text('{"flutter":"synthetic"}')
                output = root / 'output'
                output.mkdir()
                summary = output / 'summary.json'
                summary.write_text(json.dumps({'passed': True}))

                def query(_):
                    if mutate:
                        lock.write_text(LOCK + '\n# changed\n')
                        return {'results': [{}]}
                    raise OSError('synthetic network failure')

                with self.assertRaises((OSError, ValueError)):
                    run(root, output, query)
                self.assertFalse(summary.exists())


if __name__ == '__main__':
    unittest.main()
