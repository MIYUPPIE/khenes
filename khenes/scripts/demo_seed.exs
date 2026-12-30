# Demo content for looking at the screens with real people, real speech and
# real pictures. Everything here is made on this machine (ffmpeg's own voice,
# flat shapes), so nothing needs a licence. Use a throwaway database:
#
#     export DEV_DB=khenes_design RTMP_PORT=19351 PORT=4321
#     mix ecto.create && mix ecto.migrate && mix run scripts/demo_seed.exs
#
# Signs in as ada@example.com / demo-password-123.

import Ecto.Query

alias Khenes.{Accounts, Posts, Profiles, Repo, Social}
alias Khenes.Media.Storage, as: AudioStorage
alias Khenes.Posts.Storage, as: ImageStorage

if Repo.config()[:database] == "khenes_dev", do: raise("set DEV_DB to a throwaway database")

ago = fn minutes -> DateTime.utc_now(:second) |> DateTime.add(-minutes, :minute) end

person = fn name, tagline, bio ->
  email = (name |> String.split() |> hd() |> String.downcase()) <> "@example.com"
  {:ok, user} = Accounts.register_user(%{email: email})

  user
  |> Accounts.User.password_changeset(%{password: "demo-password-123"})
  |> Repo.update!()
  |> Accounts.User.confirm_changeset()
  |> Repo.update!()

  {:ok, _} =
    user.id
    |> Profiles.get_by_user_id()
    |> Profiles.update_profile(%{display_name: name, tagline: tagline, bio: bio})

  user
end

ada = person.("Ada Obi", "Stories from the old market road.", "I host the Saturday story circle.")
tunde = person.("Tunde Bello", "Talking drum, poetry and late nights.", nil)

mira =
  person.("Mira Hassan", "I record what elders remember.", "History teacher. Kano, then Accra.")

kwame = person.("Kwame Mensah", "Football, buses and Accra traffic.", nil)
zainab = person.("Zainab Yusuf", "Recipes my aunties never wrote down.", nil)
chidi = person.("Chidi Eze", "Fixing radios since 1998.", nil)
folake = person.("Folake Adeyemi", "Choir on Sunday, code on Monday.", nil)

for {a, b} <- [
      {ada, tunde},
      {ada, mira},
      {ada, kwame},
      {tunde, ada},
      {mira, ada},
      {zainab, ada},
      {tunde, mira},
      {kwame, tunde},
      {chidi, mira},
      {folake, mira},
      {zainab, folake}
    ],
    do: {:ok, _} = Social.cling(a.id, b.id)

# ── Recordings: each line is spoken on its own, so its timing is exact ──

tmp = Path.join(System.tmp_dir!(), "khenes_demo_#{System.unique_integer([:positive])}")
File.mkdir_p!(tmp)

ffmpeg = fn args ->
  {_, 0} = System.cmd("ffmpeg", ~w(-hide_banner -loglevel error -y) ++ args)
end

speak = fn name, voice, lines ->
  {paths, segments, _} =
    lines
    |> Enum.with_index()
    |> Enum.reduce({[], [], 0}, fn {line, i}, {paths, segments, at} ->
      text = Path.join(tmp, "#{name}_#{i}.txt")
      wav = Path.join(tmp, "#{name}_#{i}.wav")
      File.write!(text, line)

      ffmpeg.([
        "-f",
        "lavfi",
        "-i",
        "flite=textfile=#{text}:voice=#{voice},apad=pad_dur=0.6",
        "-ar",
        "48000",
        wav
      ])

      ms = Khenes.Media.ffprobe_duration_ms(wav)
      segment = %{text: line, start_ms: at, end_ms: at + ms - 600}
      {[wav | paths], [segment | segments], at + ms}
    end)

  list = Path.join(tmp, "#{name}.list")
  File.write!(list, paths |> Enum.reverse() |> Enum.map_join("\n", &"file '#{&1}'"))
  out = Path.join(tmp, "#{name}.m4a")
  ffmpeg.(~w(-f concat -safe 0 -i #{list} -c:a aac -b:a 64k #{out}))
  {:ok, url} = AudioStorage.put(out, "demo/#{name}.m4a", "audio/mp4")
  {:ok, bars} = Khenes.Media.Waveform.bars(out)

  %{
    url: url,
    bars: bars,
    ms: Khenes.Media.ffprobe_duration_ms(out),
    segments: Enum.reverse(segments)
  }
end

river =
  speak.("river", "slt", [
    "My grandmother said the river gave a warning, if you knew how to listen.",
    "The frogs went quiet first. Then the dogs.",
    "She woke my mother, and my mother woke the whole street, one door at a time.",
    "People carried what they could. Pots, blankets, a radio, a goat that did not want to go.",
    "By midnight the water was at the market. By two it was at the church steps.",
    "Nobody was lost that night, because one old woman noticed the frogs.",
    "So when you say that nobody listens to old people, remember who saved this town.",
    "That is the story as she told it to me, and now I have told it to you."
  ])

radio =
  speak.("radio", "kal", [
    "Today, a radio from 1974 that has not made a sound in twenty years.",
    "First, never plug it in just to see what happens. That is how you make smoke.",
    "Look at the capacitors. If the top is swollen, it has retired.",
    "I replaced three of them, and cleaned the dial with a little spirit.",
    "Now listen. That is Lagos. Clear as morning."
  ])

market =
  speak.("market", "awb", [
    "The bus conductor has a voice like a trumpet.",
    "He can sell you a seat that does not exist, on a bus that has already left.",
    "And you will thank him for it."
  ])

# ── Pictures: flat shapes, two colours each ─────────────────────────────

picture = fn name, background, shapes ->
  image =
    Enum.reduce(shapes, Image.new!(1200, 900, color: background), fn {x, y, r, color}, image ->
      Image.compose!(image, Image.Shape.circle!(r, fill_color: color, stroke_color: color),
        x: x,
        y: y
      )
    end)

  path = Path.join(tmp, "#{name}.jpg")
  Image.write!(image, path, quality: 85)
  {:ok, url} = ImageStorage.put(path, "demo/#{name}.jpg", "image/jpeg")
  %{url: url, byte_size: File.stat!(path).size}
end

pots = [
  picture.("pots1", "#c8553d", [{160, 220, 260, "#f2d0a9"}, {620, 120, 330, "#588b8b"}]),
  picture.("pots2", "#2f4858", [{260, 90, 360, "#f6ae2d"}]),
  picture.("pots3", "#e0d5c1", [{90, 260, 220, "#8c2f39"}, {480, 260, 220, "#461220"}])
]

drum = [picture.("drum", "#6b2737", [{320, 170, 280, "#e08e45"}])]

# ── Posts, oldest first ─────────────────────────────────────────────────

at = fn post, minutes ->
  Repo.update_all(from(p in Posts.Post, where: p.id == ^post.id), set: [inserted_at: ago.(minutes)])
  post
end

tiding = fn who, minutes, body ->
  {:ok, post} = Posts.create_tiding(who.id, %{"body" => body})
  at.(post, minutes)
end

recording = fn who, minutes, title, audio ->
  {:ok, post} =
    Posts.create_audio_post(
      who.id,
      %{"title" => title, "duration_ms" => audio.ms, "waveform" => audio.bars},
      %{url: audio.url, byte_size: 1}
    )

  at.(post, minutes)
end

for {who, i} <- Enum.with_index(List.duplicate([tunde, mira, kwame], 8) |> List.flatten()) do
  tiding.(who, 5_000 + i * 700, Enum.at([
      "The generator next door has been keeping time better than I do.",
      "Found a notebook from 1987 with every wedding song the choir ever sang.",
      "If the bus says two minutes, bring a chair.",
      "Somebody's auntie has just taken over the microphone. We are in safe hands."
    ], rem(i, 4)))
end

recording.(mira, 2_900, "The night the river rose", river)
{:ok, photos} = Posts.create_image_post(tunde.id, %{"title" => "New skin on the drum."}, drum)
at.(photos, 1_700)
tiding.(kwame, 1_300, "The derby is on Sunday. I have already lost my voice.")
recording.(kwame, 900, "A seat that does not exist", market)

{:ok, set} =
  Posts.create_image_post(mira.id, %{"title" => "Three pots from the old kiln."}, pots)

at.(set, 420)
tiding.(chidi, 300, "Bring me your dead radios. I am serious.")
recording.(chidi, 260, "A radio from 1974", radio)

mine = tiding.(ada, 180, "First gathering this Saturday. Bring a story.")

first =
  tiding.(
    tunde,
    35,
    "Practising the new piece tonight. If the line holds I will open the room at eight and we can work through it together."
  )

# ── What people did with them ───────────────────────────────────────────

for {who, post, kind} <- [
      {ada, first, :heart},
      {mira, first, :heart},
      {kwame, first, :torch},
      {mira, mine, :torch},
      {tunde, mine, :heart},
      {zainab, mine, :heart},
      {folake, mine, :heart},
      {chidi, set, :heart}
    ],
    do: :ok = Posts.toggle_reaction(who.id, post.id, kind)

for {who, body} <- [
      {tunde, "I will bring the one about the two hunters."},
      {mira, "Saturday works for me. I have an old one from Kano."},
      {zainab, "Can I bring food instead?"}
    ],
    do: {:ok, _} = Posts.add_comment(who.id, mine.id, body)

File.rm_rf!(tmp)
# What people have planned, from the next hour to next week.
plan = fn who, title, minutes, fields ->
  # Lagos is an hour ahead of UTC. On the quarter, as people plan.
  at = DateTime.utc_now(:second) |> DateTime.add(minutes + 60, :minute) |> DateTime.to_naive()
  at = %{at | minute: div(at.minute, 15) * 15, second: 0}

  {:ok, gathering} =
    Khenes.Plans.plan(
      who.id,
      Map.merge(
        %{
          "title" => title,
          "local_time" => NaiveDateTime.to_iso8601(at),
          "time_zone" => "Africa/Lagos"
        },
        fields
      )
    )

  gathering
end

circle =
  plan.(ada, "Saturday story circle", 3 * 24 * 60, %{
    "repeats" => "weekly",
    "note" =>
      "Three stories from the old market road, and one of yours. Bring something warm to drink."
  })

market = plan.(mira, "How the market sounded in 1962", 55, %{"note" => "With my aunt Hadiza, 84."})
plan.(tunde, "Drum and verse, late", 26 * 60, %{})
plan.(folake, "Choir rehearsal, open to all", 6 * 24 * 60, %{"repeats" => "weekly"})

for person <- [tunde, mira, zainab], do: :ok = Khenes.Plans.remind(circle.id, {:user, person.id})
for person <- [ada, kwame], do: :ok = Khenes.Plans.remind(market.id, {:user, person.id})

IO.puts("seeded: sign in as ada@example.com / demo-password-123")
