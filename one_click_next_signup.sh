#!/usr/bin/env bash
set -euo pipefail

### ─────────────────────────────────────────────────────────────────────────────
### Configurable variables (override via env before running)
### ─────────────────────────────────────────────────────────────────────────────
PROJECT_DIR="${PROJECT_DIR:-/opt/next-signup}"
APP_NAME="${APP_NAME:-next-signup}"
APP_PORT="${APP_PORT:-3000}"
RUN_USER="${RUN_USER:-$SUDO_USER:-$USER}"
NODE_MAJOR="${NODE_MAJOR:-20}"
OVERWRITE="${OVERWRITE:-1}"               # 1 = overwrite existing files; 0 = keep
CREATE_SYSTEMD="${CREATE_SYSTEMD:-1}"     # 1 = create systemd service; 0 = skip

### ─────────────────────────────────────────────────────────────────────────────
need() { command -v "$1" >/dev/null 2>&1 || { echo "❌ Missing required command: $1"; exit 1; }; }
msg()  { printf "\n\033[1;32m%s\033[0m\n" "$*"; }
warn() { printf "\n\033[1;33m%s\033[0m\n" "$*"; }
err()  { printf "\n\033[1;31m%s\033[0m\n" "$*"; }

# Ensure we have basic tools
need curl
need sed
need awk

# Sudo helper
if [ "$(id -u)" -ne 0 ]; then
  SUDO="sudo"
else
  SUDO=""
fi

### ─────────────────────────────────────────────────────────────────────────────
### Detect OS and install system packages
### ─────────────────────────────────────────────────────────────────────────────
if [ -f /etc/os-release ]; then . /etc/os-release; else err "No /etc/os-release found"; fi

is_apt=false; is_dnf=false; is_yum=false
case "${ID:-}" in
  ubuntu|debian) is_apt=true ;;
  amzn)          is_dnf=true ;;   # Amazon Linux 2023
  rhel|rocky|almalinux|fedora) is_dnf=true ;;
  centos)        is_yum=true ;;
  *) case "${ID_LIKE:-}" in
       *debian*) is_apt=true ;;
       *rhel*|*fedora*) is_dnf=true ;;
     esac
  ;;
esac

msg "Installing system dependencies (Node.js ${NODE_MAJOR} LTS, SQLite, build tools)..."
if $is_apt; then
  $SUDO apt-get update -y
  $SUDO apt-get install -y ca-certificates curl build-essential sqlite3 unzip
  curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | $SUDO -E bash -
  $SUDO apt-get install -y nodejs
elif $is_dnf; then
  $SUDO dnf -y install ca-certificates curl sqlite tar gcc gcc-c++ make unzip
  curl -fsSL "https://rpm.nodesource.com/setup_${NODE_MAJOR}.x" | $SUDO -E bash -
  $SUDO dnf -y install nodejs
elif $is_yum; then
  $SUDO yum -y install ca-certificates curl sqlite tar gcc gcc-c++ make unzip
  curl -fsSL "https://rpm.nodesource.com/setup_${NODE_MAJOR}.x" | $SUDO -E bash -
  $SUDO yum -y install nodejs
else
  err "Unsupported OS. Install Node.js ${NODE_MAJOR}+, SQLite, and build tools manually."
fi

node -v; npm -v

### ─────────────────────────────────────────────────────────────────────────────
### Create project directory
### ─────────────────────────────────────────────────────────────────────────────
msg "Preparing project directory: $PROJECT_DIR"
$SUDO mkdir -p "$PROJECT_DIR"
$SUDO chown -R "${RUN_USER}:${RUN_USER}" "$PROJECT_DIR"
cd "$PROJECT_DIR"

write_file() {
  local path="$1"; shift
  local content="$*"
  if [ -f "$path" ] && [ "$OVERWRITE" != "1" ]; then
    warn "Skipping existing file (OVERWRITE=0): $path"
    return 0
  fi
  mkdir -p "$(dirname "$path")"
  printf "%s" "$content" > "$path"
}

### ─────────────────────────────────────────────────────────────────────────────
### Write project files
### ─────────────────────────────────────────────────────────────────────────────

# package.json
write_file package.json "$(cat <<'JSON'
{
  "name": "my-next-signup",
  "private": true,
  "version": "0.1.0",
  "scripts": {
    "dev": "next dev",
    "build": "next build",
    "start": "next start",
    "prisma:generate": "prisma generate",
    "prisma:migrate": "prisma migrate dev --name init"
  },
  "dependencies": {
    "next": "14.2.5",
    "react": "18.3.1",
    "react-dom": "18.3.1",
    "zod": "3.23.8",
    "@prisma/client": "5.18.0",
    "nodemailer": "6.9.14"
  },
  "devDependencies": {
    "typescript": "5.6.2",
    "@types/node": "20.12.12",
    "@types/react": "18.3.3",
    "@types/react-dom": "18.3.0",
    "prisma": "5.18.0"
  }
}
JSON
)"

# next.config.ts
write_file next.config.ts "$(cat <<'TS'
import type { NextConfig } from 'next';

const nextConfig: NextConfig = {
  reactStrictMode: true,
};

export default nextConfig;
TS
)"

# tsconfig.json
write_file tsconfig.json "$(cat <<'JSON'
{
  "compilerOptions": {
    "target": "ES2022",
    "lib": ["dom", "dom.iterable", "es2022"],
    "allowJs": false,
    "skipLibCheck": true,
    "strict": true,
    "noEmit": true,
    "esModuleInterop": true,
    "module": "ESNext",
    "moduleResolution": "Bundler",
    "resolveJsonModule": true,
    "isolatedModules": true,
    "jsx": "preserve",
    "plugins": [{ "name": "next" }],
    "baseUrl": ".",
    "paths": { "@/*": ["./*"] }
  },
  "include": ["next-env.d.ts", "**/*.ts", "**/*.tsx", ".next/types/**/*.ts"],
  "exclude": ["node_modules"]
}
JSON
)"

# next-env.d.ts
write_file next-env.d.ts "$(cat <<'TS'
/// <reference types="next" />
/// <reference types="next/image-types/global" />
// NOTE: This file should not be edited
TS
)"

# app/layout.tsx
write_file app/layout.tsx "$(cat <<'TSX'
export const metadata = {
  title: 'Signup',
  description: 'Simple signup that stores to SQLite and emails admin',
};

import './globals.css';

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body>{children}</body>
    </html>
  );
}
TSX
)"

# app/page.tsx
write_file app/page.tsx "$(cat <<'TSX'
'use client';

import { useState } from 'react';
import { z } from 'zod';

const FormSchema = z.object({
  name: z.string().min(1, 'Name is required').max(100),
  email: z.string().email('Valid email required').max(255),
});
type FormData = z.infer<typeof FormSchema>;

export default function Page() {
  const [form, setForm] = useState<FormData>({ name: '', email: '' });
  const [loading, setLoading] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  async function onSubmit(e: React.FormEvent) {
    e.preventDefault();
    setMessage(null);

    const parsed = FormSchema.safeParse(form);
    if (!parsed.success) {
      setMessage(parsed.error.errors[0]?.message ?? 'Invalid input');
      return;
    }

    setLoading(true);
    try {
      const res = await fetch('/api/signup', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(parsed.data),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || 'Request failed');

      setMessage('Signed up!');
      if (data.mailPreviewUrl) {
        const note = ` — Email preview: ${data.mailPreviewUrl}`;
        setMessage((prev) => (prev ? prev + note : note));
        console.log('Email preview:', data.mailPreviewUrl);
      }
      setForm({ name: '', email: '' });
    } catch (err: any) {
      setMessage(err.message || 'Something went wrong');
    } finally {
      setLoading(false);
    }
  }

  return (
    <main className="min-h-dvh flex items-center justify-center p-6">
      <div className="w-full max-w-md rounded-2xl shadow p-6 border">
        <h1 className="text-2xl font-semibold mb-4">Sign up</h1>
        <form onSubmit={onSubmit} className="space-y-4">
          <div>
            <label className="block text-sm font-medium">Name</label>
            <input
              className="mt-1 w-full border rounded-xl p-2"
              value={form.name}
              onChange={(e) => setForm((f) => ({ ...f, name: e.target.value }))}
              placeholder="Your name"
              required
            />
          </div>
          <div>
            <label className="block text-sm font-medium">Email</label>
            <input
              className="mt-1 w-full border rounded-xl p-2"
              value={form.email}
              onChange={(e) => setForm((f) => ({ ...f, email: e.target.value }))}
              placeholder="you@example.com"
              type="email"
              required
            />
          </div>
          <button
            type="submit"
            disabled={loading}
            className="w-full rounded-xl py-2 border font-medium hover:shadow"
          >
            {loading ? 'Submitting…' : 'Create account'}
          </button>
        </form>
        {message && <p className="mt-4 text-sm">{message}</p>}
      </div>
    </main>
  );
}
TSX
)"

# app/globals.css
write_file app/globals.css "$(cat <<'CSS'
* { box-sizing: border-box; }
body { margin: 0; font-family: ui-sans-serif, system-ui, -apple-system, Segoe UI, Roboto, Helvetica, Arial, "Apple Color Emoji", "Segoe UI Emoji"; }
CSS
)"

# app/api/signup/route.ts
write_file app/api/signup/route.ts "$(cat <<'TS'
import { NextResponse } from 'next/server';
import { z } from 'zod';
import { prisma } from '@/lib/db';
import { sendAdminEmail } from '@/lib/mailer';

const SignupSchema = z.object({
  name: z.string().min(1).max(100),
  email: z.string().email().max(255),
});

export async function POST(req: Request) {
  try {
    const json = await req.json();
    const parsed = SignupSchema.safeParse(json);
    if (!parsed.success) {
      return NextResponse.json({ error: 'Invalid input', details: parsed.error.format() }, { status: 400 });
    }

    const { name, email } = parsed.data;

    const user = await prisma.user.upsert({
      where: { email },
      update: { name },
      create: { name, email },
    });

    const mail = await sendAdminEmail({ name: user.name, email: user.email });

    return NextResponse.json({ ok: true, mailPreviewUrl: mail.previewUrl });
  } catch (err: any) {
    console.error('Signup error:', err);
    return NextResponse.json({ error: 'Server error' }, { status: 500 });
  }
}
TS
)"

# lib/db.ts
write_file lib/db.ts "$(cat <<'TS'
import { PrismaClient } from '@prisma/client';

const globalForPrisma = globalThis as unknown as { prisma?: PrismaClient };

export const prisma =
  globalForPrisma.prisma ??
  new PrismaClient({
    log: process.env.NODE_ENV === 'development' ? ['query', 'error', 'warn'] : ['error']
  });

if (process.env.NODE_ENV !== 'production') globalForPrisma.prisma = prisma;
TS
)"

# lib/mailer.ts
write_file lib/mailer.ts "$(cat <<'TS'
import nodemailer from 'nodemailer';

export type MailResult = { ok: boolean; previewUrl?: string };

function fromEnvOrNull(key: string) {
  const v = process.env[key];
  return v && v.trim().length > 0 ? v : null;
}

export async function createTransport() {
  const SMTP_URL = fromEnvOrNull('SMTP_URL');
  const SMTP_HOST = fromEnvOrNull('SMTP_HOST');
  const SMTP_PORT = fromEnvOrNull('SMTP_PORT');
  const SMTP_USER = fromEnvOrNull('SMTP_USER');
  const SMTP_PASS = fromEnvOrNull('SMTP_PASS');

  if (SMTP_URL) {
    return nodemailer.createTransport(SMTP_URL);
  }
  if (SMTP_HOST) {
    return nodemailer.createTransport({
      host: SMTP_HOST,
      port: Number(SMTP_PORT ?? 587),
      secure: false,
      auth: SMTP_USER && SMTP_PASS ? { user: SMTP_USER, pass: SMTP_PASS } : undefined,
    });
  }

  // Fallback: Ethereal for dev/testing
  const acc = await nodemailer.createTestAccount();
  return nodemailer.createTransport({
    host: 'smtp.ethereal.email',
    port: 587,
    secure: false,
    auth: { user: acc.user, pass: acc.pass },
  });
}

export async function sendAdminEmail({ name, email }: { name: string; email: string }): Promise<MailResult> {
  const admin = process.env.ADMIN_EMAIL;
  if (!admin) throw new Error('ADMIN_EMAIL is not set');

  const transport = await createTransport();

  const info = await transport.sendMail({
    from: process.env.MAIL_FROM ?? 'no-reply@example.com',
    to: admin,
    subject: 'New signup received',
    text: `A new user signed up.\nName: ${name}\nEmail: ${email}`,
    html: `<p><b>New signup</b></p><p>Name: ${name}<br/>Email: ${email}</p>`,
  });

  const previewUrl = (nodemailer as any).getTestMessageUrl?.(info) as string | undefined;
  return { ok: true, previewUrl };
}
TS
)"

# prisma/schema.prisma
write_file prisma/schema.prisma "$(cat <<'PRISMA'
generator client {
  provider = "prisma-client-js"
}

datasource db {
  provider = "sqlite"
  url      = env("DATABASE_URL")
}

model User {
  id        Int      @id @default(autoincrement())
  name      String
  email     String   @unique
  createdAt DateTime @default(now())
}
PRISMA
)"

# .env (if absent)
if [ ! -f .env ]; then
write_file .env "$(cat <<'ENV'
DATABASE_URL="file:./prisma/dev.db"

# Email settings
ADMIN_EMAIL="admin@example.com"
MAIL_FROM="no-reply@example.com"

# Optional SMTP for real delivery (else Ethereal preview is used)
# SMTP_URL=
# SMTP_HOST=
# SMTP_PORT=587
# SMTP_USER=
# SMTP_PASS=
ENV
)"
else
  warn ".env already exists; leaving unchanged."
fi

# .gitignore (useful if you later git-init)
write_file .gitignore "$(cat <<'GIT'
node_modules
.next
out
.env
prisma/*.db
prisma/*.db-journal
GIT
)"

# INSTRUCTIONS.md
write_file INSTRUCTIONS.md "$(cat <<'MD'
# How to Use

1) Set environment values in `.env`:
   - `ADMIN_EMAIL` (recipient for notifications)
   - Optional SMTP vars; otherwise Ethereal preview links are returned

2) Start (systemd service is created by the setup script):
   - `sudo systemctl status next-signup`
   - `sudo journalctl -u next-signup -f`

3) Open the app on `http://<server-ip>:3000` (ensure firewall/Security Group allows inbound 3000).

4) On signup, data is stored in `prisma/dev.db` (SQLite). API may return an `mailPreviewUrl` if Ethereal is used.
MD
)"

### ─────────────────────────────────────────────────────────────────────────────
### Install Node deps, Prisma, build
### ─────────────────────────────────────────────────────────────────────────────
msg "Installing npm dependencies..."
if [ -f package-lock.json ]; then npm ci; else npm install; fi

msg "Initializing Prisma (SQLite)"
npx prisma generate
# Try deploy, otherwise initialize dev migration
npx prisma migrate deploy || npx prisma migrate dev --name init --skip-seed

msg "Building Next.js app"
npm run build

### ─────────────────────────────────────────────────────────────────────────────
### Create and start systemd service
### ─────────────────────────────────────────────────────────────────────────────
if [ "$CREATE_SYSTEMD" = "1" ]; then
  msg "Creating systemd service ${APP_NAME}.service"
  SERVICE_PATH="/etc/systemd/system/${APP_NAME}.service"
  APP_DIR="$(pwd)"

  $SUDO bash -c "cat > '$SERVICE_PATH' <<UNIT
[Unit]
Description=Next.js Signup App
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=${APP_DIR}
Environment=PORT=${APP_PORT}
EnvironmentFile=${APP_DIR}/.env
Environment=PATH=/usr/local/bin:/usr/bin:/bin
User=${RUN_USER}
ExecStart=/usr/bin/env bash -lc 'NODE_ENV=production npm start'
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT"

  $SUDO systemctl daemon-reload
  $SUDO systemctl enable "${APP_NAME}.service"
  $SUDO systemctl restart "${APP_NAME}.service"

  msg "Service started. Useful commands:"
  echo "  sudo systemctl status ${APP_NAME}"
  echo "  sudo journalctl -u ${APP_NAME} -f"
else
  warn "CREATE_SYSTEMD=0 — skipping systemd. Run manually with:"
  echo "  PORT=${APP_PORT} NODE_ENV=production npm start"
fi

msg "✅ Finished! Expose TCP ${APP_PORT} on your cloud firewall/Security Group."

