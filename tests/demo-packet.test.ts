import test from 'node:test'; import assert from 'node:assert/strict'; import { readFileSync } from 'node:fs';
import { isDemoRecipient } from '../src/lib/demoLogic.ts'; import { computeStock, lineAmount } from '../src/lib/logic.ts';
const sql = readFileSync(new URL('../supabase/migrations/005_packet_only_demo_seed.sql', import.meta.url), 'utf8');
test('005 seeds packet products only and never truncates or deletes', () => {
  assert.equal((sql.match(/'packet',(500|1000),/g) ?? []).length, 3); assert.ok(!/'ml'/.test(sql)); assert.ok(!/\btruncate\b|\bdelete from\b/i.test(sql));
});
test('demo recipients are preview-only; real customers and edited numbers are not', () => {
  assert.ok(isDemoRecipient('batch', '+919999900003'));
  assert.ok(!isDemoRecipient(null, '+919999900003')); assert.ok(!isDemoRecipient('batch', '+919876543210'));
});
test('packet stock and amounts are counts; loose milk still works', () => {
  assert.equal(computeStock({ opening: 0, loaded: 10, wastage: 1 }, [{ status: 'DELIVERED', actualQty: 4 }]).remaining, 5);
  assert.equal(lineAmount(3, 3000, 'packet'), 9000); assert.equal(lineAmount(1500, 6000, 'ml'), 9000);
});
