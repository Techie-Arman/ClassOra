This is a [Next.js](https://nextjs.org) project bootstrapped with [`create-next-app`](https://nextjs.org/docs/app/api-reference/cli/create-next-app).

## Getting Started

First, run the development server:

```bash
npm run dev
# or
yarn dev
# or
pnpm dev
# or
bun dev
```

Open [http://localhost:3000](http://localhost:3000) with your browser to see the result.

You can start editing the page by modifying `app/page.tsx`. The page auto-updates as you edit the file.

This project uses [`next/font`](https://nextjs.org/docs/app/building-your-application/optimizing/fonts) to automatically optimize and load [Geist](https://vercel.com/font), a new font family for Vercel.

## Supabase Setup

1. Create a Supabase project and run [`supabase/schema.sql`](supabase/schema.sql) in its SQL Editor.
2. Enable Email and Password sign-in and signup. Add each development and production `/auth/callback` URL to Authentication > URL Configuration. Student signups receive the student role from the database trigger. Professor signups are held as pending requests and do not receive professor access until approved.

	Review requests in the SQL Editor:

	```sql
	SELECT user_id, email, full_name, created_at
	FROM public.professor_signup_requests
	WHERE status = 'pending'
	ORDER BY created_at;
	```

	Approve a request by promoting the profile and updating its request record:

	```sql
	UPDATE public.profiles
	SET role = 'professor'
	WHERE id = 'AUTH_USER_UUID';

	UPDATE public.professor_signup_requests
	SET status = 'approved', reviewed_at = NOW()
	WHERE user_id = 'AUTH_USER_UUID';
	```

	For Auth users created before the signup trigger was installed, create the trusted profile manually. Never assign roles from user-editable metadata or expose profile updates to users. For example:

	```sql
	INSERT INTO public.profiles (id, email, full_name, role)
	SELECT id, email, 'Professor Name', 'professor'
	FROM auth.users
	WHERE email = 'professor@example.edu'
	ON CONFLICT (id) DO UPDATE
	SET email = EXCLUDED.email,
		 full_name = EXCLUDED.full_name,
		 role = EXCLUDED.role;
	```

	Use `student` instead of `professor` for existing student accounts. The signup form is available from both portal login screens; professor privileges remain admin-approved.
3. Add the project URL and publishable key to `.env.local`:

	```env
	NEXT_PUBLIC_SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co
	NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
	```

	The older `NEXT_PUBLIC_SUPABASE_ANON_KEY` name is also supported. Never put a Supabase secret or service-role key in a `NEXT_PUBLIC_` variable.
4. Ensure `public` is enabled in the project's Data API exposed schemas. The schema grants signed-in access and uses RLS to restrict each row by profile role, course owner, or enrollment.

Local demo data stays in the browser database and is not uploaded to Supabase.

## Learn More

To learn more about Next.js, take a look at the following resources:

- [Next.js Documentation](https://nextjs.org/docs) - learn about Next.js features and API.
- [Learn Next.js](https://nextjs.org/learn) - an interactive Next.js tutorial.

You can check out [the Next.js GitHub repository](https://github.com/vercel/next.js) - your feedback and contributions are welcome!

## Deploy on Vercel

The easiest way to deploy your Next.js app is to use the [Vercel Platform](https://vercel.com/new?utm_medium=default-template&filter=next.js&utm_source=create-next-app&utm_campaign=create-next-app-readme) from the creators of Next.js.

Check out our [Next.js deployment documentation](https://nextjs.org/docs/app/building-your-application/deploying) for more details.
