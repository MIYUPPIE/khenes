defmodule KhenesWeb.CalendarController do
  @moduledoc """
  A planned Gathering for the calendar people already look at: as an iCalendar
  file (RFC 5545), which Apple's, Outlook's and most others open, and as a link
  for Google's. It works for anyone, without an account and on any phone.
  """

  use KhenesWeb, :controller

  alias Khenes.Gatherings
  alias Khenes.Gatherings.Gathering

  # How long a Gathering takes is not known before; an hour keeps the evening free.
  @lasts_s 3600

  def ics(conn, %{"id" => id}) do
    case Gatherings.get(id) do
      %{scheduled_for: at} = gathering when at != nil ->
        conn
        |> put_resp_content_type("text/calendar")
        |> put_resp_header("content-disposition", ~s(attachment; filename="khenes.ics"))
        |> send_resp(200, event(Khenes.Repo.preload(gathering, user: :profile)))

      _ ->
        raise Ecto.NoResultsError, queryable: Gathering
    end
  end

  defp event(gathering) do
    link = url(~p"/gatherings/#{gathering.id}")

    [
      "BEGIN:VCALENDAR",
      "VERSION:2.0",
      "PRODID:-//Khenes//Gatherings//EN",
      "METHOD:PUBLISH",
      "BEGIN:VEVENT",
      # The same for good, so that adding it again after it was moved replaces it.
      "UID:#{gathering.id}@khenes",
      "SEQUENCE:#{DateTime.to_unix(gathering.updated_at)}",
      "DTSTAMP:#{stamp(gathering.updated_at)}",
      "DTSTART:#{stamp(gathering.scheduled_for)}",
      "DTEND:#{stamp(DateTime.add(gathering.scheduled_for, @lasts_s))}",
      "SUMMARY:#{text(gathering.title)}",
      "DESCRIPTION:#{text(description(gathering, link))}",
      "URL:#{link}",
      "STATUS:#{if gathering.status == :cancelled, do: "CANCELLED", else: "CONFIRMED"}",
      "BEGIN:VALARM",
      "ACTION:DISPLAY",
      "TRIGGER:-PT10M",
      "DESCRIPTION:#{text(gathering.title)}",
      "END:VALARM",
      "END:VEVENT",
      "END:VCALENDAR"
    ]
    |> Enum.map_join(&(fold(&1) <> "\r\n"))
  end

  @doc "A page of Google Calendar with everything filled in."
  def google_url(gathering) do
    link = url(~p"/gatherings/#{gathering.id}")
    ends = DateTime.add(gathering.scheduled_for, @lasts_s)

    "https://calendar.google.com/calendar/render?" <>
      URI.encode_query(
        action: "TEMPLATE",
        text: gathering.title,
        dates: "#{stamp(gathering.scheduled_for)}/#{stamp(ends)}",
        details: description(gathering, link)
      )
  end

  defp description(gathering, link) do
    [
      "Live on Khenes with #{gathering.user.profile.display_name}.",
      gathering.note,
      "Listen: #{link}"
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  defp stamp(at), do: Calendar.strftime(at, "%Y%m%dT%H%M%SZ")

  defp text(words) do
    words
    |> String.replace("\\", "\\\\")
    |> String.replace(";", "\\;")
    |> String.replace(",", "\\,")
    |> String.replace(~r/\r\n|\r|\n/, "\\n")
  end

  # No line may be longer than 75 bytes; it goes on after a line break and a
  # space. Never in the middle of a letter.
  defp fold(line), do: line |> String.graphemes() |> fold(0, [])
  defp fold([], _size, done), do: done |> Enum.reverse() |> IO.iodata_to_binary()

  defp fold([letter | rest], size, done) do
    next = size + byte_size(letter)

    if next > 73,
      do: fold(rest, byte_size(letter) + 1, [letter, "\r\n " | done]),
      else: fold(rest, next, [letter | done])
  end
end
