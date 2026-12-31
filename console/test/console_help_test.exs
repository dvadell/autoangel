defmodule Console.HelpTest do
  use ExUnit.Case, async: true

  alias Console.Glossary

  test "every entry has an id, a short text and a long text, and ids are unique" do
    entries = Enum.flat_map(Glossary.sections(), & &1.entries)
    ids = Enum.map(entries, & &1.id)

    assert ids == Enum.uniq(ids)
    assert Enum.all?(entries, &(&1.short != "" and &1.long != "" and &1.term != ""))
  end

  test "every kind, classification and baseline type the Engine writes has an entry" do
    for kind <- ~W(value level_shift drift missing), do: assert(Glossary.kind_id(kind))
    for class <- ~W(metric_silent target_down), do: assert(Glossary.class_id(class))

    for type <- ~W(robust seasonal_daily seasonal_weekly seasonal_period),
        do: assert(Glossary.baseline_id(type))
  end

  test "unknown values get no tip" do
    assert Glossary.kind_id("nope") == nil
    assert Glossary.baseline_id(nil) == nil
  end
end
