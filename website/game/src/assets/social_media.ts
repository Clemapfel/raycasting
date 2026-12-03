export enum SocialMediaPlatform {
    BLUESKY = "Bluesky",
    TWITTER = "Twitter",
    INSTAGRAM = "Instagram",
    TIKTOK = "TikTok",
    YOUTUBE = "Youtube",
    DISCORD = "Discord",
    KICKSTARTER = "Kickstart",
    GITHUB = "Github",
    STEAM = "Steam",
    ITCH = "Itch.io"
}

export const SocialMediaLinks: Record<SocialMediaPlatform, string | undefined> = {
    [SocialMediaPlatform.DISCORD]     : "https://discord.com/users/1564781745579229347",
    [SocialMediaPlatform.BLUESKY]     : "https://bsky.app/profile/chromavoid.bsky.social",
    [SocialMediaPlatform.STEAM]       : "https://store.steampowered.com/app/TODO",
    [SocialMediaPlatform.ITCH]        : "https://chromavoid.itch.io/",
    [SocialMediaPlatform.TWITTER]     : undefined, //"https://twitter.com/todo",
    [SocialMediaPlatform.INSTAGRAM]   : undefined, //"https://instagram.com/todo",
    [SocialMediaPlatform.TIKTOK]      : undefined, //"https://www.tiktok.com/@chromavoidgame",
    [SocialMediaPlatform.YOUTUBE]     : "https://www.youtube.com/@chromavoidgame",
    [SocialMediaPlatform.KICKSTARTER] : undefined, //"https://kickstarter.com/profile/todo",
    [SocialMediaPlatform.GITHUB]      : undefined //"https://github.com/todo",
}

import bluesky_svg from "./socials/bluesky.svg";
import discord_svg from "./socials/discord.svg";
import steam_svg from "./socials/steam.svg";
import itch_svg from "./socials/itch.svg";
import twitter_svg from "./socials/twitter.svg";
import instagram_svg from "./socials/instagram.svg";
import tiktok_svg from "./socials/tiktok.svg";
import youtube_svg from "./socials/youtube.svg";
import kickstarter_svg from "./socials/kickstarter.svg";
import github_svg from "./socials/github.svg";

export const SocialMediaIcons: Record<SocialMediaPlatform, ImageMetadata> = {
    [SocialMediaPlatform.BLUESKY]     : bluesky_svg,
    [SocialMediaPlatform.DISCORD]     : discord_svg,
    [SocialMediaPlatform.STEAM]       : steam_svg,
    [SocialMediaPlatform.ITCH]        : itch_svg,
    [SocialMediaPlatform.TWITTER]     : twitter_svg,
    [SocialMediaPlatform.INSTAGRAM]   : instagram_svg,
    [SocialMediaPlatform.TIKTOK]      : tiktok_svg,
    [SocialMediaPlatform.YOUTUBE]     : youtube_svg,
    [SocialMediaPlatform.KICKSTARTER] : kickstarter_svg,
    [SocialMediaPlatform.GITHUB]      : github_svg,
}