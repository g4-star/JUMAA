-- Let each notification recipient mark only their own notification as read.
-- Column-level grants prevent users from editing notification content,
-- recipient IDs, sender information, or property ownership fields.

drop policy if exists "Recipients can mark own notifications as read"
  on public.notifications;

create policy "Recipients can mark own notifications as read"
on public.notifications
for update
to authenticated
using (user_id = (select auth.uid()))
with check (user_id = (select auth.uid()));

revoke update on public.notifications from authenticated;
grant update (is_read) on public.notifications to authenticated;
