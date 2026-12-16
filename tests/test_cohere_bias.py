from pathlib import Path
import sys
from types import SimpleNamespace

import pytest

sys.path.insert(0, str(Path(__file__).parents[1] / "WhisprStream" / "Resources"))
from asr_engine import _BiasTrie, _BiasedCohere
from asr_server import Server


def test_shared_edges_overlap_completion_and_cap():
    tree = _BiasTrie([[1, 2], [1, 2, 3, 4, 5, 6], [1, 7], [2, 8]])
    assert tree.bonuses([]) == {1: .5, 2: .5}
    active = tree.advance([], 1)
    assert tree.bonuses(active)[2] == tree.bonuses(active)[7] == 1.3
    active = tree.advance(active, 2)
    assert tree.bonuses(active)[3] == pytest.approx(.63)
    assert tree.bonuses(active)[8] == 1.3
    for token in [3, 4, 5]:
        active = tree.advance(active, token)
    assert tree.bonuses(active)[6] == 3
    assert tree.advance(active, 99) == []


def test_no_control_tokens_or_standalone_space():
    tokenizer = SimpleNamespace(get_added_tokens_decoder=lambda: {9: True},
        encode=lambda t, **kw: SimpleNamespace(ids=[0, 1, 2] if t == "福建" else [9]),
        id_to_token=lambda i: "▁")
    trie = _BiasTrie.from_text(tokenizer, "福建\n福建\n<eos>")
    assert trie.bonuses([]) == {1: .5}


def test_cohere_routing():
    server = Server.__new__(Server)
    calls = []
    server.session = SimpleNamespace(transcribe=lambda a, **kw:
        calls.append(kw) or SimpleNamespace(text="ok"))
    server._promptless_sessions = {id(server.session)}
    server._cohere_session = server.session
    server.learned_context = "other"
    server._decode_result(None, "Claude")
    server._decode_result(None, "")
    server._cohere_session = None  # promptless Qwen
    server._decode_result(None, "Claude")
    assert calls == [{"context": "Claude"}, {}, {}]


def test_mlx_gate_eos_and_chunk_reset():
    mx = pytest.importorskip("mlx.core")
    raw = [4., 3.7, 2., 1., 0.]
    model = SimpleNamespace(config=SimpleNamespace(eos_token_id=4),
        decode=lambda *args: mx.array([[raw]]))
    view = _BiasedCohere(model, _BiasTrie([[1, 2], [2], [3]]))
    def step(ids):
        return view.decode(mx.array([ids]), None, None, None)[0,-1].tolist()
    assert step([8, 9]) == pytest.approx([4, 4.2, 2.25, 1, 0])
    assert step([1])[2] == pytest.approx(2.65)
    assert step([8, 9])[2] == pytest.approx(2.25)
    raw[4] = 4.1
    assert step([1]) == pytest.approx(raw)


def test_live_strength_and_preview_revision():
    import threading
    server = Server.__new__(Server)
    server.lock = threading.Lock()
    server._context_revision = 0
    server._cohere_session = SimpleNamespace(bias_strength="conservative")
    tree = _BiasTrie([[1, 2]])
    values = []
    for name in ["conservative", "balanced", "strong"]:
        server.set_vocabulary_strength(name)
        server.set_vocabulary_strength(name)
        view = _BiasedCohere(None, tree, server._cohere_session.bias_strength)
        values.append(tree.bonuses([], view.preset)[1])
    assert values == [0.5, 1.5, 3.5]
    assert server._context_revision == 2
    server.set_vocabulary_strength("invalid")
    assert server._cohere_session.bias_strength == "conservative"


def test_beam_live_switch():
    import threading
    server = Server.__new__(Server)
    server.lock = threading.Lock()
    server._context_revision = 0
    server._cohere_session = SimpleNamespace(beam_search=False)
    for value in (True, True, False):
        server.set_beam_search(value)
        assert server._cohere_session.beam_search is value
    assert server._context_revision == 2


def test_beam_lookahead_and_eos():
    mx = pytest.importorskip("mlx.core")
    from mlx_audio.lm.models.cache import KVCache
    cache = [{"self": KVCache(), "cross": None}]
    calls = []

    def decode(ids, memory, valid, layers):
        calls.append(ids.tolist())
        kv = layers[0]["self"]
        x = mx.ones((1, 1, ids.shape[1], 2))
        kv.update_and_fetch(x, x)
        if ids.shape[1] > 1:
            row = [5., 4.3, 0., 0., 0.]
        elif ids.item() == 1:
            row = [0., 0., 9., 0., 0.]
        elif ids.item() == 2:
            row = [0., 0., 0., 0., 9.]
        else:
            row = [1., 1., 1., 1., 0.]
        return mx.array([[row]])

    model = SimpleNamespace(config=SimpleNamespace(eos_token_id=4), decode=decode)
    view = _BiasedCohere(model, _BiasTrie([[1, 2]]), beam_search=True)
    assert view.decode(mx.array([[7, 8]]), None, None, cache).argmax().item() == 1
    assert cache[0]["self"].offset == 2
    assert [[0]] in calls and [[1]] in calls
    calls.clear()
    assert view.decode(mx.array([[2]]), None, None, cache).argmax().item() == 4
    assert len(calls) == 1


@pytest.mark.parametrize("strength,expected", [
    ("conservative", 0), ("balanced", 1), ("strong", 1),
])
def test_beam_completion_only(strength, expected):
    mx = pytest.importorskip("mlx.core")
    def decode(ids, memory, valid, cache):
        # Identical future evidence. Only a full entry can offset a 2-point gap.
        row = [5., 3., 0., 0.] if ids.shape[1] > 1 else [0., 0., 0., 9.]
        return mx.array([[row]])
    model = SimpleNamespace(config=SimpleNamespace(eos_token_id=3), decode=decode)
    for path, winner in [([1], expected), ([1, 2], 0)]:
        view = _BiasedCohere(model, _BiasTrie([path]), strength, True)
        assert view.decode(mx.array([[7, 8]]), None, None, []).argmax().item() == winner
