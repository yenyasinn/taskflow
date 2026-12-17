# Review (example)

## Logging

Logs go to a log search system and are grouped there by message text (`docs/logs.md`):

- **The message text is completely static.** No `@placeholder`, interpolation
  (`"...$var..."`), or `sprintf()` in the text.
- **Variable values go in separate context fields**, with keys without `@`.
- A log call where a value is pasted into the text is a WARNING.
- `Error::logException($logger, $e)` without a message of its own is also a violation: it
  needs static text for the failed operation and a context with the entity ID.

```php
// WRONG
$this->logger->error('Payment @id was approved, but no handler is registered', ['@id' => $payment->id()]);
// RIGHT
$this->logger->error('A payment was approved, but no handler is registered for it.', ['payment_id' => $payment->id()]);
```

## `docs/features/*` documentation

A document describes how a feature works now. Implementation details and the history of
decisions belong in the plan or MR — MINOR.
