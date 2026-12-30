import { db, SyncQueueItem } from '../db/dexie';
import { createClient } from '../supabase/client';
import { getStoredUser } from '../auth';
import type { AppUser } from '../auth';
import type {
  Assessment,
  AssessmentGroup,
  AssessmentScore,
  AttendanceRecord,
  AttendanceSession,
  Course,
  CorrectionRequest,
  Enrollment,
  LeaveGrant,
} from '@/types/database';

export type SyncState = 'synced' | 'pending' | 'syncing' | 'offline' | 'error';

type SyncListener = (state: SyncState, pendingCount: number, errorMessage?: string) => void;

class SyncEngine {
  private listeners: Set<SyncListener> = new Set();
  private isProcessing = false;
  private currentStatus: SyncState = 'synced';
  private lastError = '';

  constructor() {
    if (typeof window !== 'undefined') {
      window.addEventListener('online', () => {
        this.triggerSync();
      });
      window.addEventListener('offline', () => {
        this.notify('offline', 0);
      });
    }
  }

  public subscribe(listener: SyncListener): () => void {
    this.listeners.add(listener);
    this.updatePendingCount();
    return () => this.listeners.delete(listener);
  }

  private notify(state: SyncState, count: number, errorMessage = '') {
    this.currentStatus = state;
    this.lastError = errorMessage;
    this.listeners.forEach((fn) => fn(state, count, errorMessage));
  }

  public async updatePendingCount() {
    try {
      const activeUserId = getStoredUser()?.id;
      const queuedItems = await db.syncQueue.toArray();
      const visibleItems = activeUserId
        ? queuedItems.filter((item) => item.actorId === activeUserId)
        : [];
      const pendingCount = visibleItems.filter((item) => item.status === 'pending').length;
      const failedCount = visibleItems.filter((item) => item.status === 'failed').length;
      const count = pendingCount + failedCount;
      const firstFailure = visibleItems.find(
        (item) => item.status === 'failed' && item.errorMessage
      );
      if (typeof navigator !== 'undefined' && !navigator.onLine) {
        this.notify('offline', count);
      } else if (failedCount > 0) {
        this.notify(
          'error',
          count,
          firstFailure?.errorMessage || this.lastError || 'Some changes could not be saved to Supabase.'
        );
      } else if (count > 0) {
        this.notify('pending', count);
      } else {
        this.notify('synced', 0);
      }
    } catch {
      // IndexedDB might not be initialized yet
    }
  }

  public async queueMutation(
    table: string,
    operation: 'upsert' | 'delete',
    payload: Record<string, unknown>
  ): Promise<string> {
    const client_mutation_id = crypto.randomUUID ? crypto.randomUUID() : `mut_${Date.now()}_${Math.random()}`;
    const actor = getStoredUser();

    const mutationIdSupported = table === 'attendance_records' || table === 'assessment_scores';
    const mutationPayload = { ...payload };
    if (mutationIdSupported) mutationPayload.client_mutation_id = client_mutation_id;
    else delete mutationPayload.client_mutation_id;

    const queueItem: SyncQueueItem = {
      table,
      operation,
      payload: mutationPayload,
      client_mutation_id,
      actorId: actor?.id,
      status: 'pending',
      createdAt: Date.now(),
    };

    await db.syncQueue.add(queueItem);
    await this.updatePendingCount();

    // Trigger sync in background if online
    if (typeof navigator !== 'undefined' && navigator.onLine) {
      this.triggerSync();
    }

    return client_mutation_id;
  }

  public async triggerSync() {
    if (this.isProcessing) return;
    if (typeof navigator !== 'undefined' && !navigator.onLine) {
      const count = await db.syncQueue.where('status').equals('pending').count();
      this.notify('offline', count);
      return;
    }

    const supabase = createClient();
    if (!supabase) {
      await this.updatePendingCount();
      return;
    }

    const { data: authData, error: authError } = await supabase.auth.getUser();
    if (authError || !authData.user) {
      await this.updatePendingCount();
      return;
    }

    this.isProcessing = true;
    try {
      const pendingItems = await db.syncQueue.where('status').equals('pending').toArray();
      const ownedItems = pendingItems.filter((item) => item.actorId === authData.user.id);
      if (ownedItems.length === 0) {
        await this.updatePendingCount();
        this.isProcessing = false;
        return;
      }

      this.notify('syncing', ownedItems.length);

      for (const item of ownedItems) {
        try {
          if (item.id) await db.syncQueue.update(item.id, { status: 'syncing' });
          if (item.operation === 'upsert') {
            let conflictTarget = 'id';
            const mutationIdSupported = item.table === 'attendance_records' || item.table === 'assessment_scores';
            const payload = { ...item.payload };
            if (!mutationIdSupported) delete payload.client_mutation_id;

            if (item.table === 'attendance_records') {
              conflictTarget = 'session_id,enrollment_id';
            } else if (item.table === 'assessment_scores') {
              conflictTarget = 'assessment_id,enrollment_id';
            }

            const { error } = await supabase
              .from(item.table)
              .upsert(payload, { onConflict: conflictTarget });

            if (error) throw error;
          } else if (item.operation === 'delete') {
            const { error } = await supabase
              .from(item.table)
              .delete()
              .eq('id', item.payload.id as string);

            if (error) throw error;
          }

          if (item.id) {
            await db.syncQueue.delete(item.id);
          }
        } catch (error) {
          if (item.id) {
            const errorMessage = error instanceof Error
              ? error.message
              : 'Supabase rejected this change. Check your account access and retry.';
            this.lastError = errorMessage;
            await db.syncQueue.update(item.id, {
              status: 'failed',
              errorMessage,
            });
          }
        }
      }

      await this.updatePendingCount();
    } finally {
      this.isProcessing = false;
    }

    const remainingItems = await db.syncQueue.where('status').equals('pending').toArray();
    if (remainingItems.some((item) => item.actorId === authData.user.id)) {
      await this.triggerSync();
    }
  }

  public async retryFailed() {
    const supabase = createClient();
    if (!supabase) return;
    const { data } = await supabase.auth.getUser();
    if (!data.user) return;
    await db.syncQueue
      .where('status')
      .equals('failed')
      .filter((item) => item.actorId === data.user.id)
      .modify((item) => {
        item.status = 'pending';
        delete item.errorMessage;
      });
    await this.triggerSync();
  }

  public async pullLatest(user: AppUser) {
    const supabase = createClient();
    if (!supabase) return;

    const { data: authData, error: authError } = await supabase.auth.getUser();
    if (authError || authData.user?.id !== user.id) {
      this.notify('error', 0, 'Your Supabase session could not be verified. Sign in again to refresh your classes.');
      return;
    }

    const { data: profile, error: profileError } = await supabase
      .from('profiles')
      .select('role')
      .eq('id', user.id)
      .single();
    if (profileError || profile?.role !== user.role) {
      this.notify('error', 0, 'Your ClassOra role could not be verified. Contact your administrator.');
      return;
    }

    const results = await Promise.all([
      supabase.from('courses').select('*'),
      supabase.from('enrollments').select('*'),
      supabase.from('attendance_sessions').select('*'),
      supabase.from('attendance_records').select('*'),
      supabase.from('leave_grants').select('*'),
      supabase.from('assessment_groups').select('*'),
      supabase.from('assessments').select('*'),
      supabase.from('assessment_scores').select('*'),
      supabase.from('correction_requests').select('*'),
    ]);
    const failedResult = results.find((result) => result.error);
    if (failedResult?.error) {
      this.notify('error', 0, `Could not refresh Supabase data: ${failedResult.error.message}`);
      return;
    }

    const [courses, enrollments, sessions, records, leaves, groups, assessments, scores, corrections] = results;
    const enrollmentRows = (enrollments.data || []) as unknown as Enrollment[];
    const sessionRows = (sessions.data || []) as unknown as AttendanceSession[];
    const assessmentRows = (assessments.data || []) as unknown as Assessment[];
    const enrollmentById = new Map(enrollmentRows.map((enrollment) => [enrollment.id, enrollment]));
    const sessionById = new Map(sessionRows.map((session) => [session.id, session]));
    const assessmentById = new Map(assessmentRows.map((assessment) => [assessment.id, assessment]));
    const correctionRows = ((corrections.data || []) as unknown as CorrectionRequest[]).map((correction) => {
      const enrollment = enrollmentById.get(correction.enrollment_id);
      const targetDescription = correction.target_type === 'attendance'
        ? (() => {
            const session = sessionById.get(correction.target_id);
            return session ? `${session.session_date} (${session.slot_label})` : 'Session Attendance';
          })()
        : assessmentById.get(correction.target_id)?.title || 'Assessment Score';

      return {
        ...correction,
        student_name: enrollment?.student_name,
        roll_number: enrollment?.roll_number,
        target_description: targetDescription,
      };
    });
    await db.transaction(
      'rw',
      [
        db.courses,
        db.enrollments,
        db.attendance_sessions,
        db.attendance_records,
        db.leave_grants,
        db.assessment_groups,
        db.assessments,
        db.assessment_scores,
        db.correction_requests,
      ],
      async () => {
        await db.courses.bulkPut((courses.data || []) as unknown as Course[]);
        await db.enrollments.bulkPut(enrollmentRows);
        await db.attendance_sessions.bulkPut(sessionRows);
        await db.attendance_records.bulkPut((records.data || []) as unknown as AttendanceRecord[]);
        await db.leave_grants.bulkPut((leaves.data || []) as unknown as LeaveGrant[]);
        await db.assessment_groups.bulkPut((groups.data || []) as unknown as AssessmentGroup[]);
        await db.assessments.bulkPut(assessmentRows);
        await db.assessment_scores.bulkPut((scores.data || []) as unknown as AssessmentScore[]);
        await db.correction_requests.bulkPut(correctionRows);
      }
    );
    await this.updatePendingCount();
  }
}

export const syncEngine = new SyncEngine();
