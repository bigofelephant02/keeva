import gi

gi.require_version('Atspi', '2.0')
from gi.repository import Atspi


def walk(node, depth=0):
    if depth > 12:
        return []
    try:
        result = [(node.get_name(), node.get_role_name())]
        for index in range(node.get_child_count()):
            result.extend(walk(node.get_child_at_index(index), depth + 1))
        return result
    except Exception:
        return []


items = []
for index in range(Atspi.get_desktop_count()):
    items.extend(walk(Atspi.get_desktop(index)))
for name, role in items:
    if name and ('Keeplune' in name or '密码库' in name):
        print(f'{role}: {name}')
assert any(name == '打开密码库' and 'push button' in role.lower() for name, role in items)
assert any(name == '新建密码库' and 'push button' in role.lower() for name, role in items)
