import pytest


@pytest.fixture
def config_home(tmp_path, monkeypatch):
    monkeypatch.setenv("PAICER_HOME", str(tmp_path))
    return tmp_path


def test_read_config_missing_returns_empty(config_home):
    from paicer.config import read_config
    assert read_config() == {}


def test_write_and_read_config(config_home):
    from paicer.config import read_config, write_config
    write_config({"plan": "/tmp/plan.yaml", "units": "metric"})
    cfg = read_config()
    assert cfg["plan"] == "/tmp/plan.yaml"
    assert cfg["units"] == "metric"


def test_format_follows_the_plan_unless_configured(config_home):
    from paicer.config import get_format, write_config
    assert (get_format("metric"), get_format("imperial")) == ("a4", "letter")
    write_config({"units": "imperial", "format": "a4"})
    assert get_format("imperial") == "a4"


def test_get_plan_path_from_config(config_home):
    from paicer.config import get_plan_path, write_config
    write_config({"plan": "/tmp/myplan.yaml"})
    assert get_plan_path() == "/tmp/myplan.yaml"


def test_get_garmin_email(config_home):
    from paicer.config import get_garmin_email, write_config
    write_config({"garmin_email": "tom@example.com"})
    assert get_garmin_email() == "tom@example.com"


def test_get_garmin_email_missing(config_home):
    from paicer.config import get_garmin_email
    assert get_garmin_email() is None


def test_prompt_stores_absolute_path(config_home, monkeypatch):
    from paicer.config import prompt_and_save_plan_path, get_plan_path
    monkeypatch.chdir(config_home)
    path = config_home / "plan.yaml"
    path.touch()
    monkeypatch.setattr("click.prompt", lambda *args, **kwargs: "plan.yaml")
    assert prompt_and_save_plan_path() == str(path.resolve())
    monkeypatch.chdir(config_home.parent)
    assert get_plan_path() == str(path.resolve())
