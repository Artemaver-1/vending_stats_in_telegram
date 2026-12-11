import logging
from pathlib import Path

from aiogram import Router
from aiogram.exceptions import TelegramBadRequest
from aiogram.filters import CommandStart
from aiogram.types import FSInputFile, InlineKeyboardMarkup, Message, WebAppInfo
from aiogram.utils.keyboard import InlineKeyboardBuilder

from app.bot.webapp_link import WebAppLink
from app.db.models import User

router = Router(name="common")
logger = logging.getLogger(__name__)

WELCOME_PICTURE = Path(__file__).parents[2] / "webapp" / "static" / "welcome.jpg"

ADMIN_WELCOME = (
    "<b>силомеры.рф</b> — панель управления\n\n"
    "Задачи, статистика, оплата аренды и прибыль — всё в приложении 👇"
)
SERVICE_WELCOME = "<b>Обслуживание силомеров</b>\n\nВаши задачи и отчёты — в приложении 👇"


class WelcomePicture:
    """Cache Telegram file IDs; upload the bundled file directly on a polling host."""

    def __init__(self, path: Path) -> None:
        self.path = path
        self.file_id: str | None = None

    def input(self, link: WebAppLink, media_url: str | None = None) -> str | FSInputFile:
        if self.file_id:
            return self.file_id
        # Only serverless deployments explicitly use a relay for media. The public
        # Mini App address is not necessarily reachable by Telegram's image fetcher.
        if media_url:
            return media_url.rstrip("/") + "/static/" + self.path.name
        return FSInputFile(self.path)

    def remember(self, message: Message) -> None:
        if message.photo:
            self.file_id = message.photo[-1].file_id


welcome_picture = WelcomePicture(WELCOME_PICTURE)


def open_app_keyboard(link: WebAppLink, user: User) -> InlineKeyboardMarkup | None:
    if link.url is None:
        return None
    builder = InlineKeyboardBuilder()
    builder.button(text="📱 Открыть приложение", web_app=WebAppInfo(url=link.url))
    return builder.as_markup()


@router.message(CommandStart())
async def start(
    message: Message, user: User, webapp: WebAppLink, media_url: str | None = None
) -> None:
    if message.bot is not None:
        await webapp.apply(message.bot, [user])
    keyboard = open_app_keyboard(webapp, user)
    if keyboard is None:
        await message.answer("Приложение запускается, отправьте /start через минуту.")
        return

    if user.is_admin:
        picture = welcome_picture.input(webapp, media_url)
        if isinstance(picture, FSInputFile) and not welcome_picture.path.is_file():
            logger.warning("Welcome image file is missing; using text")
            await message.answer(ADMIN_WELCOME, reply_markup=keyboard)
            return
        try:
            sent = await message.answer_photo(picture, caption=ADMIN_WELCOME, reply_markup=keyboard)
        except (TelegramBadRequest, OSError):
            # A stale file_id or a failed relay fetch must not break /start.
            welcome_picture.file_id = None
            if isinstance(picture, str) and welcome_picture.path.is_file():
                try:
                    sent = await message.answer_photo(
                        FSInputFile(welcome_picture.path),
                        caption=ADMIN_WELCOME,
                        reply_markup=keyboard,
                    )
                except (TelegramBadRequest, OSError):
                    logger.warning("Welcome image upload failed; using text")
                    await message.answer(ADMIN_WELCOME, reply_markup=keyboard)
                    return
            else:
                logger.warning("Welcome image unavailable; using text")
                await message.answer(ADMIN_WELCOME, reply_markup=keyboard)
                return
        welcome_picture.remember(sent)
    else:
        await message.answer(SERVICE_WELCOME, reply_markup=keyboard)


@router.message()
async def everything_else(message: Message, user: User, webapp: WebAppLink) -> None:
    # The chat itself has no features: anything typed just points back to the Mini App.
    await message.answer(
        "Всё делается в приложении 👇", reply_markup=open_app_keyboard(webapp, user)
    )
