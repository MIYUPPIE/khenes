defmodule Khenes.Posts.Storage do
  @moduledoc """
  Persists a post-media file (already resized/normalized by the caller)
  under `key` and returns its public URL.

  Writes to R2/S3 when `:khenes, :uploads_bucket` is configured (prod);
  otherwise falls back to `priv/static/uploads/<key>`, served by
  `Plug.Static` — no cloud credentials needed for local dev.
  """

  require Logger

  @doc "path is a local file path (e.g. from an upload's temp location)."
  def put(path, key, content_type) do
    case Application.get_env(:khenes, :uploads_bucket) do
      nil -> put_local(path, key)
      bucket -> put_remote(path, key, content_type, bucket)
    end
  end

  defp put_local(path, key) do
    dest = Path.join(local_dir(), key)
    File.mkdir_p!(Path.dirname(dest))
    File.cp!(path, dest)
    {:ok, "/uploads/#{key}"}
  end

  @doc "Removes a file `put/3` stored. A file that is already gone is not an error."
  def delete("/uploads/" <> key), do: local_dir() |> Path.join(key) |> File.rm()

  def delete(url) do
    with bucket when is_binary(bucket) <- Application.get_env(:khenes, :uploads_bucket),
         base = Application.fetch_env!(:khenes, :cdn_base_url) <> "/",
         true <- String.starts_with?(url, base) do
      bucket |> ExAws.S3.delete_object(String.replace_prefix(url, base, "")) |> ExAws.request()
    end
  end

  # Test env points this at a scratch dir (see config/test.exs) so test runs
  # don't leave real files under priv/static/uploads.
  defp local_dir do
    Application.get_env(:khenes, :uploads_local_dir) ||
      Path.join([:code.priv_dir(:khenes), "static", "uploads"])
  end

  defp put_remote(path, key, content_type, bucket) do
    body = File.read!(path)

    case ExAws.S3.put_object(bucket, key, body, content_type: content_type) |> ExAws.request() do
      {:ok, _} ->
        base = Application.fetch_env!(:khenes, :cdn_base_url)
        {:ok, "#{base}/#{key}"}

      {:error, reason} ->
        Logger.error("R2 upload failed for #{key}: #{inspect(reason)}")
        {:error, reason}
    end
  end
end
