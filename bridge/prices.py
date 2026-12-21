"""Claude's per-token prices, used only to estimate what a call cost when Claude Code never
reported it: Tito stopped the call (4 minutes for an answer, 20 for a repo) before its result.

Source: https://platform.claude.com/docs/en/about-claude/pricing, read 27 Nov 2026. Dollars per
million tokens. Checked against Claude Code's own figure on two real Haiku 5.5 calls: these
prices give $0.00118489 and $0.0000675, the same as its total_cost_usd to the last digit.
When prices change, update this table; a model not listed gets no estimate.
"""
from decimal import Decimal as D

# input, 5-minute cache write, 1-hour cache write, cache read, output
PER_MILLION = {
    "claude-haiku-5-5": (D("0.10"), D("0.125"), D("0.20"), D("0.01"), D("0.50")),
    "claude-sonnet-5-5": (D("2"), D("2.50"), D("4"), D("0.10"), D("10")),
    "claude-opus-5-5": (D("4"), D("5"), D("8"), D("0.20"), D("20")),
    "claude-sonnet-5": (D("2"), D("2.50"), D("4"), D("0.20"), D("10")),
    "claude-opus-5": (D("5"), D("6.25"), D("10"), D("0.50"), D("25")),
    "claude-fable-5-2": (D("8"), D("10"), D("16"), D("0.20"), D("40")),
    "claude-haiku-4-5": (D("1"), D("1.25"), D("2"), D("0.10"), D("5")),
}
# Haiku 5.5 costs more for a request whose prompt (input plus cache reads and writes) is over
# 100,000 tokens.
LONG_PROMPT = {"claude-haiku-5-5": (100_000, (D("0.50"), D("0.625"), D("1"), D("0.05"), D("2.50")))}


def request_cost(model, usage):
    """What one model request cost, from the usage it reported; None for an unlisted model."""
    prices = PER_MILLION.get(_base(model))
    if prices is None:
        return None
    n = lambda key: D(int(usage.get(key) or 0))
    split = usage.get("cache_creation") or {}
    write_5m = D(int(split.get("ephemeral_5m_input_tokens") or 0))
    write_1h = D(int(split.get("ephemeral_1h_input_tokens") or 0))
    # Without the split, Claude Code's writes are 1-hour ones (seen on every call so far).
    if not split:
        write_1h = n("cache_creation_input_tokens")
    prompt = n("input_tokens") + write_5m + write_1h + n("cache_read_input_tokens")
    if _base(model) in LONG_PROMPT and prompt > LONG_PROMPT[_base(model)][0]:
        prices = LONG_PROMPT[_base(model)][1]
    inp, w5, w1, read, out = prices
    total = (n("input_tokens") * inp + write_5m * w5 + write_1h * w1
             + n("cache_read_input_tokens") * read + n("output_tokens") * out)
    return total / D(1_000_000)


def _base(model):
    # "claude-haiku-5-5-20261001" or "claude-haiku-5-5[1m]" -> "claude-haiku-5-5"
    model = (model or "").split("[")[0]
    for name in sorted(PER_MILLION, key=len, reverse=True):
        if model == name or model.startswith(name + "-"):
            return name
    return model
