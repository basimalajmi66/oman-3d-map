"""Rules from texts without buy / sell words (the Dart twin is checked by the parity test)."""

from uata.strategy.infer_rules import infer_rules, propose_from_indicators, read_rules


def test_side_from_the_condition():
    r = read_rules("RSI below 30 at support.", "v")
    assert [(x.actions, x.conditions, x.location) for x in r] == [(["act_buy"], ["oversold", "rsi", "support"], "v · inferred")]
    assert read_rules("الشمعة الحمراء تحت خط بولينجر السفلي")[0].actions == ["act_buy"]  # below the lower band
    assert read_rules("Price closes above the Ichimoku cloud.")[0].actions == ["act_buy"]
    assert read_rules("السعر تحت سحابة إيشيموكو")[0].actions == ["act_sell"]
    assert read_rules("Stochastic crosses down from overbought")[0].actions == ["act_sell"]


def test_stated_rules_are_not_repeated_and_unclear_sentences_are_left_out():
    text = "Sell when RSI is overbought at resistance. MACD and the trend. Welcome to the channel."
    rules = read_rules(text)
    assert len(rules) == 1 and rules[0].location == ""  # the stated rule only; "MACD and the trend" has no side
    assert infer_rules("Buy: RSI oversold")[0].actions == ["act_buy"]  # stated action without "if / when"


def test_proposal_from_chart_labels():
    rules = read_rules("AUD/NZD OTC\nAlligator (13, 8, 5)\nParabolic SAR", "img")
    assert [(x.text, x.actions) for x in rules] == [("buy: alligator, sar", ["act_buy"]), ("sell: alligator, sar", ["act_sell"])]
    assert propose_from_indicators("ADX 14") == []  # a filter alone is no proposal
    assert propose_from_indicators("Hello") == []
    assert "oversold" in propose_from_indicators("RSI 14")[0].conditions
