defmodule KhenesWeb.UploadsTest do
  use KhenesWeb.ConnCase, async: true

  alias Khenes.Posts.Storage

  @moduletag :tmp_dir

  test "a stored photo can be fetched at its address, until it is deleted", c do
    source = Path.join(c.tmp_dir, "photo.jpg")
    File.write!(source, "a photo")
    {:ok, url} = Storage.put(source, "test/#{Ecto.UUID.generate()}.jpg", "image/jpeg")

    conn = get(c.conn, url)
    assert response(conn, 200) == "a photo"
    assert response_content_type(conn, :jpg) =~ "image/jpeg"

    Storage.delete(url)
    assert c.conn |> get(url) |> response(404)
  end

  test "nothing outside the folder can be fetched through it", %{conn: conn} do
    for path <- ["/uploads/../../mix.exs", "/uploads/%2e%2e/%2e%2e/mix.exs"] do
      response =
        try do
          get(conn, path).status
        rescue
          error -> Plug.Exception.status(error)
        end

      assert response in [400, 403, 404]
    end
  end
end
