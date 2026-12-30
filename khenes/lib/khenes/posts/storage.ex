defmodule Khenes.Posts.Storage do
  @moduledoc """
  Persists a post-media file (already resized/normalized by the caller)
  under `key` and returns its public URL.

  Writes to R2/S3 when `:khenes, :uploads_bucket` is configured (prod);
  otherwise to `<local_dir>/<key>`, which `KhenesWeb.Endpoint` serves under
  `/uploads`. That is `priv/static/uploads` in development. In production it is
  `MEDIA_ROOT/uploads`: inside the release it would be lost with every deploy.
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

  @doc "Where photos are kept on this machine. Tests and production set their own."
  def local_dir do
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
