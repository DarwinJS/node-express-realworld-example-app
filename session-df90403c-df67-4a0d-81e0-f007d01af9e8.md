# OpenSpec GitLab integration setup

**Session ID:** ses_d61113d94ffeGMYyZHZxgBGkdf
**Created:** 12/22/2026, 1:06:17 PM
**Updated:** 12/22/2026, 5:13:00 PM

---

## User

openspec discover Let users delete their account

---

## Assistant

I’m treating “openspec discover” as OpenSpec explore mode. I’ll inspect the current specs and code for account and user behavior first, then I’ll ask one focused discovery question.

---

## Assistant

I found that the app already supports user create, login, read, and update, but it has no account-delete endpoint. The Prisma schema already sets `onDelete: Cascade` for authored articles and comments, so a hard delete can remove some related data automatically. The main unknown is how to handle follow and favorite relations from other users.

---

## Assistant

My recommendation is **hard delete all** for this app.

Why this fits this codebase:
- The app is a RealWorld-style example app with a simple user model and no audit, recovery, or moderation system.
- The Prisma schema already leans toward hard deletion:
  - `Article.author` has `onDelete: Cascade`
  - `Comment.author` has `onDelete: Cascade`
- There is no existing concept of:
  - deactivated users
  - tombstone users
  - anonymous authors
  - retention or restore flows

So the simplest and most coherent behavior is:

```text
DELETE /api/user
  authenticated user
      |
      v
delete current user row
      |
      +--> delete authored articles
      +--> delete authored comments
      +--> remove follow/favorite join relations
```

## What I found

Current account API:
- `POST /api/users`
- `POST /api/users/login`
- `GET /api/user`
- `PUT /api/user`

There is **no delete-account endpoint** now.

Relevant files:
- `src/app/routes/auth/auth.controller.ts`
- `src/app/routes/auth/auth.service.ts`
- `src/prisma/schema.prisma`

Current schema behavior:
- authored articles cascade on user delete
- authored comments cascade on user delete
- follow/favorite many-to-many cleanup likely depends on Prisma join-table handling, and should be verified during implementation

## Recommended product behavior

Suggested behavior for “Let users delete their account”:

- Add `DELETE /api/user`
- Require authentication
- Delete the current user account permanently
- Return `204 No Content`
- After deletion, the old token no longer works
- User’s own articles and comments are removed
- Follow/favorite links involving that user are removed

## Tradeoffs

### Option I recommend: hard delete
Pros:
- Fits the current schema
- Smallest implementation
- Easy to explain
- No fake “anonymous user” behavior

Cons:
- Deletes authored content
- No recovery path

### Alternative: keep content visible
Pros:
- Preserves published content

Cons:
- Needs a bigger design change:
  - nullable author references or placeholder owner
  - new disabled/deleted account state
  - rules for login, profile, favorites, follows, comments
  - UI/API decisions for deleted authors

That feels too large for this app unless preserving content is a firm requirement.

## What we figured out

**The problem**: users can create and update accounts, but cannot remove them.

**Recommended approach**: add authenticated hard delete for the current user.

**Open question resolved by recommendation**: preserve content or not. I recommend **do not preserve it** in this app.

If you want, I can next capture this as an OpenSpec change proposal for account deletion.

---

## User

openspec explore - check for collateral problems created by the approach you have outlined so far. Be sure you are fully mindful of how related data might be affected.

---

## Assistant

I’ll inspect the related schema, services, and tests for follows, favorites, comments, and profile lookups so I can surface collateral risks before we turn this into a change.

---

## Assistant

The hard-delete approach still looks like the best fit, but there are **collateral risks we should account for explicitly**. The biggest point is not the delete endpoint itself. It is the effect on relationship data and on assumptions in read paths.

## Bottom line

I still recommend:

- `DELETE /api/user`
- authenticated only
- permanent deletion
- `204 No Content`

But I would not treat it as “just delete the user row”. We should design it as:

```text
delete current user
  + verify how Prisma handles follow/favorite join rows
  + verify feed/profile/article reads stay valid after deletion
  + add tests for relationship cleanup
```

## What related data can be affected

From `src/prisma/schema.prisma`:

- `Article.author -> User` uses `onDelete: Cascade`
- `Comment.author -> User` uses `onDelete: Cascade`
- `User.followedBy <-> User.following` is an implicit self many-to-many
- `User.favorites <-> Article.favoritedBy` is an implicit many-to-many

So deleting a user can affect:

1. the user row
2. that user’s articles
3. comments on those deleted articles
4. that user’s standalone comments on other articles
5. follow links both directions
6. favorite links from that user to articles

## Collateral problems to watch for

### 1. Follow graph cleanup must be verified
The self-relation:

- `followedBy`
- `following`

has no explicit `onDelete` in the schema because Prisma manages the join table implicitly.

Likely outcome:
- join rows are removed automatically

But this needs verification, because otherwise:
- profile lookups could show stale `following` state
- feed queries could behave oddly if orphaned join rows remain

Affected code:
- `src/app/routes/profile/profile.service.ts`
- `src/app/routes/article/article.service.ts` in `getFeed`

`getFeed` depends on:

```ts
author: {
  followedBy: { some: { id: id } }
}
```

If follow relations are not cleaned correctly, feed behavior can drift.

### 2. Favorites cleanup must be verified
The favorites relation is also implicit many-to-many.

If a user is deleted, their favorites should disappear from:
- `favoritedBy`
- `favoritesCount`
- `favorited`

Affected code:
- `favoriteArticle`
- `unfavoriteArticle`
- article reads through `articleMapper`

Risk:
- if cleanup is incomplete, article favorite counts can become wrong.

### 3. Deleting a user deletes their articles, which also deletes comments on those articles
This is the largest product side effect.

Because:
- `Article.author` cascades on user delete
- `Comment.article` cascades on article delete

So deleting one user can delete:
- all their articles
- all comments on those articles, including comments by other users

That is a much wider blast radius than “remove my account”.

Example:

```text
User A owns Article X
User B and User C commented on Article X
User A deletes account
--> Article X is deleted
--> B and C comments on X are deleted too
```

This is consistent with hard delete, but it is important enough to make explicit in the change.

### 4. A user’s comments on other people’s articles also disappear
Because `Comment.author` cascades on user delete.

This is expected, but it means account deletion removes the user’s participation across the site, not only owned content.

### 5. Tags may become orphaned
Articles connect to tags through `tagList`.

If a deleted user owned the only article using a tag:
- the article-tag relation goes away
- the tag row itself may remain

This is not a data-integrity bug, but it can leave unused tags behind.

Affected code:
- tag reads in `src/app/routes/tag/tag.service.ts`

Question to consider:
- Is it acceptable to keep orphan tags?
For this app, I think **yes**. Cleanup can be out of scope unless the tag endpoint already expects only tags in use.

### 6. Token behavior after deletion
JWT tokens are stateless here.

`auth.required` only validates the token signature. It does not confirm the user still exists until a service query uses the id.

So after account deletion:
- the old token still parses
- routes that look up the deleted user may fail later

Current code examples:
- `getCurrentUser` calls `prisma.user.findUnique(...)` and then assumes a user exists
- it casts the result and uses `user.id`

That is risky even today. After delete, an old token can trigger null-path failures unless service methods guard for missing users.

So the delete feature exposes an existing weakness:
- authenticated routes assume the token’s user id still maps to a live user

This is the most important technical collateral issue.

### 7. Some service methods already assume user existence too strongly
Examples:
- `getCurrentUser`
- possibly `updateUser`
- follow/favorite actions that connect by id

If the authenticated user was deleted, these should return a controlled error, likely `404` or `401/403` depending on the API choice, not crash or leak a Prisma error.

### 8. Profile and article reads by username/author should remain fine
Hard delete removes the user and their authored articles.

So expected outcomes:
- `GET /profiles/:username` for deleted user -> `404`
- `GET /articles?author=<deleted>` -> empty list
- `GET /articles/feed` for followers of deleted user -> no articles from that user

This is coherent, but should be tested.

## The main design risk

The main hidden risk is:

```text
JWT says user id exists
but DB row is gone
--> services may crash or return inconsistent errors
```

So if we do this feature, I would want one explicit rule:

- any authenticated service path must handle “user no longer exists” safely

That matters not only for account deletion. It is also good defensive behavior.

## Recommended guardrails for the future change

If we capture this as a change, I would include these checks:

### Required behavior
- `DELETE /api/user` deletes the current user
- returns `204`
- later use of the same token does not succeed as if the user still exists

### Required verification
- follow relations are removed
- favorite relations are removed
- deleted user profile returns `404`
- deleted user articles are gone
- comments authored by deleted user are gone
- comments on deleted user’s deleted articles are also gone

### Required defensive handling
- `getCurrentUser` handles missing user cleanly
- `updateUser` handles missing user cleanly
- any auth-backed service that assumes a live user id should return a controlled error

## My recommendation after this deeper check

I still recommend **hard delete**, but with this narrower, safer statement:

> Delete the user permanently and rely on relational cleanup, while explicitly hardening authenticated read/update paths against tokens that refer to deleted users.

## What we figured out

**Approach still preferred**: hard delete.

**Main collateral effects**:
- user’s articles are deleted
- comments on those articles are also deleted, even from other users
- user’s own comments elsewhere are deleted
- follow/favorite links must be verified to clean up
- old JWTs can expose missing-user assumptions

**Biggest hidden technical risk**:
- authenticated services assume the user still exists

If you want, I can next turn this discovery into an OpenSpec proposal with these collateral effects called out clearly.
