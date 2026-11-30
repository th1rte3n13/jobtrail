# JobTrail

A private job-application tracker. Sign in, paste a job advert, and JobTrail uses the Claude API to pull out the key details (company, role, salary, deadline, visa notes, requirements) into an application you can check and edit before saving. A dashboard shows your applications by status, with upcoming deadlines flagged.

## Tech stack

- **Next.js 16** (App Router) with **TypeScript** (strict mode) and **Tailwind CSS**
- **Supabase**: Auth (email and password), Postgres and Row-Level Security
- **Claude API** via the official `@anthropic-ai/sdk`, called only from server code
- **zod** for validating all form input and all AI output
- Deployed on **Vercel**

## Features

- **Paste a job advert**: Claude extracts the details into an editable form. Nothing is saved until you press Save.
- **Board by status**: columns for Saved, Applied, Interview, Offer and Rejected.
- **Deadline badges**: Overdue, Due today and Due in N days (up to 3), using UK time so badges change at UK midnight.
- **Create, edit, change status and delete** applications, all through server actions.
- **Email and password accounts** with email confirmation and protected routes.

## Security

- **Row-Level Security on every table.** Every policy limits rows to `auth.uid() = user_id`, and the anon role has no access. Queries also filter by `user_id`, and `user_id` always comes from the session, never from a form.
- **Server-only secrets.** `ANTHROPIC_API_KEY` and `RATE_LIMIT_SECRET` are only read in server code and never prefixed with `NEXT_PUBLIC_`. The service role key isn't used.
- **AI output is untrusted.** Claude's reply is parsed as JSON and checked with a strict zod schema: unknown fields are rejected, dates must be ISO dates, links must be http(s), and lengths are capped. You review it before anything is saved.
- **Prompt-injection testing.** The advert is wrapped in `<job_advert>` tags and treated as data. Any tags inside the pasted text are removed, the system prompt tells Claude to ignore instructions inside the advert, and the parser was tested with adverts containing injection attempts.
- **Input limits.** Adverts over 20,000 characters are rejected in the app and in the database.
- **Rate limits on AI calls and log-ins.** Each user can read 20 adverts an hour and 100 a day, enforced in the database. Failed log-ins are limited to 5 per email and IP, and 20 per IP, in 15 minutes.
- **HMAC-hashed rate-limit keys.** Log-in limits store only HMAC-SHA256 hashes of the email and IP, so no emails or IPs are kept, and nobody can fake a key to lock someone else out.
- **Security headers.** A Content-Security-Policy (`frame-ancestors 'none'`, `object-src 'none'`, `form-action 'self'`), plus `X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy` and `Permissions-Policy`.
- **Safe logging.** Errors record which step failed but never the API key, the advert text or database row data.
- **No raw HTML.** User and AI text is always rendered as text, never with `dangerouslySetInnerHTML`.

## Built with Claude Code

I built JobTrail with [Claude Code](https://claude.com/claude-code). Claude Code wrote the code from my step-by-step instructions and the project rules in `CLAUDE.md`. I reviewed every change, tested it, and caught and fixed problems along the way. That included asking Claude Code for a security review against the rules and the OWASP Top 10, then working through the findings.

One example: my antivirus intercepts TLS connections, so Node rejected the certificates on outgoing HTTPS calls. The quick workaround, turning off TLS checks, would have left every connection open to tampering. Instead I ran Node with `--use-system-ca`, which trusts the certificates installed in Windows while still checking every connection.

## Run it locally

You need Node.js 20.9 or later, a [Supabase](https://supabase.com) project and an [Anthropic API key](https://console.anthropic.com).

1. Install dependencies:
   ```bash
   npm install
   ```
2. Copy `.env.example` to `.env.local` and fill it in:
   - `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY` from Supabase → Project Settings → API
   - `ANTHROPIC_API_KEY` from the Anthropic Console
   - `RATE_LIMIT_SECRET`: generate one with
     ```bash
     node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
     ```
3. In the Supabase SQL editor, run the migrations in order:
   `supabase/migrations/001_applications.sql`, then `002_rate_limits.sql`.
4. Start the dev server and open http://localhost:3000:
   ```bash
   npm run dev
   ```

If HTTPS calls fail with certificate errors because your antivirus or a company proxy inspects traffic, set `NODE_OPTIONS=--use-system-ca` instead of disabling TLS verification.

## Known issues / next steps

- **Deadline reminders with n8n.** Planned: an n8n workflow that emails a reminder before each deadline.
- **Anon-callable login-failure function.** `record_login_failure` has to be callable before sign-in, so anyone with the public anon key can add rows. They can't lock out real users, because keys are HMACs, but they could fill the table. Old rows are deleted after a day; a stricter fix would add a limit on that function or move it behind an Edge Function.
- **IP header trust.** The visitor's IP comes from `x-real-ip` / `x-forwarded-for`. These can be trusted on Vercel, which sets them itself, but behind another host they could be faked to get around the per-IP log-in limit.
