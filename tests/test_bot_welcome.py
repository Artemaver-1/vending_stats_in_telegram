from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from aiogram.exceptions import TelegramBadRequest
from aiogram.methods import SendPhoto
from aiogram.types import FSInputFile

from app.bot.handlers import common
from app.bot.webapp_link import WebAppLink


def test_polling_upload_uses_bundled_image(tmp_path: Path) -> None:
    picture = common.WelcomePicture(tmp_path / "welcome.jpg")
    link = WebAppLink("https://example.org", "http://tunnel:2000")
    upload = picture.input(link)
    assert isinstance(upload, FSInputFile)
    assert Path(upload.path) == picture.path
    assert picture.input(link, "https://relay.example.org") == (
        "https://relay.example.org/static/welcome.jpg"
    )


@pytest.mark.asyncio
async def test_failed_relay_fetch_retries_local_upload(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    path = tmp_path / "welcome.jpg"
    path.write_bytes(b"test")
    picture = common.WelcomePicture(path)
    monkeypatch.setattr(common, "welcome_picture", picture)
    sent = SimpleNamespace(photo=[SimpleNamespace(file_id="cached-image")])
    error = TelegramBadRequest(SendPhoto(chat_id=1, photo="https://example.org/image"), "bad URL")
    message = SimpleNamespace(
        bot=None, answer_photo=AsyncMock(side_effect=[error, sent]), answer=AsyncMock()
    )
    link = WebAppLink("https://example.org", "http://tunnel:2000")
    await common.start(message, SimpleNamespace(is_admin=True), link, "https://relay.example.org")
    assert message.answer_photo.await_count == 2
    assert isinstance(message.answer_photo.await_args.args[0], FSInputFile)
    assert picture.file_id == "cached-image"
    message.answer.assert_not_awaited()


@pytest.mark.asyncio
async def test_failed_upload_still_returns_mini_app_button(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    path = tmp_path / "welcome.jpg"
    path.write_bytes(b"test")
    monkeypatch.setattr(common, "welcome_picture", common.WelcomePicture(path))
    error = TelegramBadRequest(SendPhoto(chat_id=1, photo="bad"), "bad photo")
    message = SimpleNamespace(
        bot=None, answer_photo=AsyncMock(side_effect=error), answer=AsyncMock()
    )
    link = WebAppLink("https://example.org", "http://tunnel:2000")
    await common.start(message, SimpleNamespace(is_admin=True), link)
    message.answer.assert_awaited_once()
    assert message.answer.await_args.kwargs["reply_markup"].inline_keyboard[0][0].web_app.url == (
        "https://example.org/app"
    )
