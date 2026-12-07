# Both bots answer getMe: checks tokens and connectivity.
for who <- [:test, :secretary] do
  {:ok, me} = ExGram.get_me(as(who))
  note("#{who} is @#{me.username}")
end

:ok
