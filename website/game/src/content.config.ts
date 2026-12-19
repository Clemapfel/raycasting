// src/content/config.ts
import { defineCollection } from "astro:content";
import { z } from "astro/zod";
import { glob } from "astro/loaders";
import { FileLoader } from "./common/file_loader.ts";

export const collections = {
    posts: defineCollection({
        loader: glob({ pattern: "*.md", base: "./src/content/posts" }),
        schema: z.object({
            title: z.string(),
            slug: z.string(),
            date: z.coerce.date(),
            abstract: z.string(),
            shader: z.string().optional(),
            locale: z.string()
        })
    }),

    pages: defineCollection({
        loader: glob({
            pattern: "**/*.{md,mdx}",
            base: "./src/content/pages"
        }),
        schema: z.object({
            language: z.string(),
            title: z.string(),
            shader: z.string()
        })
    }),

    shaders: defineCollection({
        loader: FileLoader("glsl", { base: "./src/content/shaders" }),
        schema: z.object({
            id: z.string()
        })
    })
};

