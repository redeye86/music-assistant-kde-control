from __future__ import annotations

from mock_ma_server import MockMusicAssistant
from music_assistant_models.player import Player
from music_assistant_models.player_queue import PlayerQueue

from ma_mpris_bridge.config import Config
from ma_mpris_bridge.mpris import bus_name_for
from ma_mpris_bridge.state import NO_TRACK, absolute_url, active_queue, build_state

SERVER = "http://ma.local:8095"


def _objects(mock: MockMusicAssistant, pid: str) -> tuple[Player, dict[str, PlayerQueue]]:
    player = Player.from_dict(mock.players[pid])
    queues = {k: PlayerQueue.from_dict(v) for k, v in mock.queues.items()}
    return player, queues


def test_idle_player_has_no_track() -> None:
    player, queues = _objects(MockMusicAssistant(), "kitchen")
    st = build_state(player, active_queue(player, queues), SERVER)
    assert st.playback_status == "Stopped"
    assert st.track_id == NO_TRACK
    assert st.volume == 0.3
    assert not st.can_go_next


def test_playing_queue_maps_metadata_and_controls() -> None:
    mock = MockMusicAssistant()
    mock.base_url = SERVER
    mock.start_playing("kitchen", n_items=3, index=1)
    mock.queues["kitchen"]["repeat_mode"] = "all"
    mock.queues["kitchen"]["shuffle_enabled"] = True
    player, queues = _objects(mock, "kitchen")
    queue = active_queue(player, queues)
    assert queue is not None and queue.queue_id == "kitchen"
    st = build_state(player, queue, SERVER)
    assert st.playback_status == "Playing"
    assert st.metadata["xesam:title"] == ("s", "Song 1")
    assert st.metadata["xesam:artist"] == ("as", ["Artist 1"])
    assert st.metadata["mpris:length"] == ("x", 181_000_000)
    assert st.metadata["mpris:artUrl"][1].startswith(SERVER + "/imageproxy/")
    assert st.track_id.startswith("/io/github/ma_mpris_bridge/track/")
    assert st.can_go_next and st.can_go_previous and st.can_seek and st.can_pause
    assert st.loop_status == "Playlist"
    assert st.shuffle is True


def test_position_advances_only_while_playing() -> None:
    mock = MockMusicAssistant()
    mock.start_playing("kitchen")
    player, queues = _objects(mock, "kitchen")
    st = build_state(player, active_queue(player, queues), SERVER)
    t0 = st.position_timestamp
    assert st.current_position_us(t0 + 10) == st.position_us + 10_000_000
    st.playback_status = "Paused"
    assert st.current_position_us(t0 + 10) == st.position_us
    # never beyond the track length
    st.playback_status = "Playing"
    assert st.current_position_us(t0 + 10_000) == st.length_us


def test_radio_stream_title_is_split() -> None:
    mock = MockMusicAssistant()
    mock.players["office"].update(
        playback_state="playing",
        current_media={"uri": "radio://x", "media_type": "radio", "title": "Band - Hit"},
    )
    player, queues = _objects(mock, "office")
    st = build_state(player, active_queue(player, queues), SERVER)
    assert st.metadata["xesam:title"] == ("s", "Hit")
    assert st.metadata["xesam:artist"] == ("as", ["Band"])


def test_relative_art_url_is_made_absolute() -> None:
    assert absolute_url("/imageproxy/abc", SERVER) == SERVER + "/imageproxy/abc"
    assert absolute_url("https://cdn/x.jpg", SERVER) == "https://cdn/x.jpg"
    assert absolute_url(None, SERVER) is None


def test_bus_name_is_valid() -> None:
    name = bus_name_for("ap-1a:2b:3c.local")
    assert name == "org.mpris.MediaPlayer2.musicassistant.p_ap_1a_2b_3c_local"
    assert bus_name_for("123").endswith(".p_123")
    a = bus_name_for("kitchen", "http://a:8095")
    b = bus_name_for("kitchen", "http://b:8095/")
    assert a != b
    assert a == bus_name_for("kitchen", "http://a:8095/")
    assert all(part[0].isalpha() for part in a.split("."))


def test_widget_settings_are_read(tmp_path) -> None:
    from ma_mpris_bridge.config import widget_credentials_all

    rc = tmp_path / "appletsrc"
    rc.write_text(
        "[Containments][1][Applets][5]\nplugin=io.github.redeye86.musicassistant\n\n"
        "[Containments][1][Applets][5][Configuration][General]\n"
        "serverUrl=192.168.1.10:8095/\ntoken=abc\\sdef\n\n"
        "[Containments][1][Applets][6]\nplugin=io.github.redeye86.musicassistant\n\n"
        "[Containments][1][Applets][6][Configuration][General]\nserverUrl=http://other\n\n"
        "[Containments][1][Applets][7]\nplugin=io.github.redeye86.musicassistant\n\n"
        "[Containments][1][Applets][7][Configuration][General]\n"
        "serverUrl=http://192.168.1.10:8095\ntoken=second\n"
    )
    found = widget_credentials_all(rc)
    # widget 6 has no token; widget 7 points to the same server as widget 5
    assert [(c.server_url, c.token) for c in found] == [("http://192.168.1.10:8095", "abc def")]
    assert widget_credentials_all(tmp_path / "missing") == []


def test_config_file_token_overrides_widgets(tmp_path, monkeypatch) -> None:
    monkeypatch.delenv("MA_TOKEN", raising=False)
    rc = tmp_path / "appletsrc"
    rc.write_text(
        "[C][1]\nplugin=io.github.redeye86.musicassistant\n\n"
        "[C][1][Configuration][General]\nserverUrl=http://w\ntoken=w\n"
    )
    assert [c.server_url for c in Config().credentials_list(rc)] == ["http://w"]
    explicit = Config(server_url="http://x", token="t").credentials_list(rc)
    assert [(c.server_url, c.token) for c in explicit] == [("http://x", "t")]


def test_config_roundtrip(tmp_path, monkeypatch) -> None:
    monkeypatch.delenv("MA_TOKEN", raising=False)
    monkeypatch.delenv("MA_SERVER_URL", raising=False)
    path = tmp_path / "config.toml"
    cfg = Config(server_url="http://x:8095/", token='a"b', players=["Kitchen"])
    cfg.save(path)
    assert (path.stat().st_mode & 0o777) == 0o600
    loaded = Config.load(path)
    assert loaded.token == 'a"b'
    assert loaded.players == ["Kitchen"]
    assert loaded.server_url == "http://x:8095"
    monkeypatch.setenv("MA_TOKEN", "envtoken")
    assert Config.load(path).token == "envtoken"
