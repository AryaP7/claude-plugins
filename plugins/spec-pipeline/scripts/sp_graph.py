"""Single implementation of the graph checks every validator needs.

v3 had near-identical iterative-DFS cycle detectors in validate-manifest.py and
validate-product.py. Two copies of a subtle algorithm drift; this is the one copy.
"""

def find_cycles(graph):
    """graph: {node: [deps]}. Returns a list of cycle paths, e.g. ['a','b','a']."""
    WHITE, GREY, BLACK = 0, 1, 2
    color = {n: WHITE for n in graph}
    cycles = []
    for start in graph:
        if color[start] != WHITE:
            continue
        stack = [(start, iter(graph.get(start, [])))]
        color[start] = GREY
        path = [start]
        while stack:
            node, it = stack[-1]
            nxt = next(it, None)
            if nxt is None:
                color[node] = BLACK
                stack.pop()
                path.pop()
            elif color.get(nxt) == GREY:
                cycles.append(path[path.index(nxt):] + [nxt])
                color[node] = BLACK
                stack.pop()
                path.pop()
            elif color.get(nxt) == WHITE:
                color[nxt] = GREY
                path.append(nxt)
                stack.append((nxt, iter(graph.get(nxt, []))))
    return cycles


def check_order(order, graph, label="build_order"):
    """Verify `order` is an exact permutation of graph's nodes AND topologically
    valid. Returns a list of error strings."""
    errs = []
    nodes = set(graph)
    if sorted(order) != sorted(nodes):
        missing = nodes - set(order)
        extra = set(order) - nodes
        if missing: errs.append(f"{label} omits: {', '.join(sorted(missing))}")
        if extra:   errs.append(f"{label} names unknown: {', '.join(sorted(extra))}")
        if len(order) != len(set(order)): errs.append(f"{label} contains duplicates")
        return errs
    pos = {n: i for i, n in enumerate(order)}
    for node, deps in graph.items():
        for d in deps:
            if d in pos and pos[d] > pos[node]:
                errs.append(f"{label} is not topological: '{node}' (position {pos[node]}) "
                            f"comes before its dependency '{d}' (position {pos[d]})")
    return errs


def build_graph(items, id_key="id", dep_key="depends_on", on_error=None):
    """items: list of dicts. Reports self-deps and unknown deps via on_error."""
    ids = {i.get(id_key) for i in items if i.get(id_key)}
    graph = {}
    for it in items:
        iid = it.get(id_key)
        if not iid:
            continue
        deps = it.get(dep_key) or []
        clean = []
        for d in deps:
            if d == iid:
                if on_error: on_error(f"{iid} depends on itself")
            elif d not in ids:
                if on_error: on_error(f"{iid} depends on unknown '{d}'")
            else:
                clean.append(d)
        graph[iid] = clean
    return graph
