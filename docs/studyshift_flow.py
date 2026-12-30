"""Build the integrated flow guide from this checkout. No app data or network access.

python docs/studyshift_flow.py --revision "f1656cae3c57" --trace -
Pass --trace PATH for a Markdown table relative to the docs directory.
Requires reportlab and pypdf. Use --fonts to supply a directory of Segoe UI fonts.
"""
import argparse
from pathlib import Path
from math import hypot
import sys

from pypdf import PdfReader
from reportlab.pdfgen import canvas
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.lib.colors import HexColor

DOCS = Path(__file__).resolve().parent
ROOT = DOCS.parent
OUT = DOCS / "StudyShift-Integrated-Flow.pdf"
DEFAULT = "11d1af3d0d4e"
# key | library (app/lib) | verified source anchor | related test (app/test)
INDEX = """
mode|presentation/app|class ModeSetupPage|presentation/mode_setup_page
shell|presentation/app|class ScheduleShell|presentation/schedule_shell_navigation
today|presentation/screens/schedule_pages|class TodayPage|presentation/today_page
week|presentation/screens/schedule_pages|class WeekPage|presentation/schedule_shell_navigation
work|presentation/screens/schedule_pages|class WorkPage|presentation/work_pay_period
study|presentation/screens/schedule_pages|class StudyPage|presentation/schedule_shell_navigation
plans|presentation/screens/schedule_pages|class PlansPage|presentation/schedule_shell_navigation
editor|presentation/screens/event_editor_page|class EventEditorPage|presentation/editor_viewport
save|data/schedule_repository|Future<void> save(|data/schedule_repository
import|presentation/screens/schedule_import_page|class ScheduleImportPage|presentation/schedule_import_page
commit|data/schedule_repository|applyRosterImport({|data/roster_review_integrity
engine|domain/schedule_engine|List<EventOccurrence> expand(|domain/schedule_engine
detail|presentation/widgets/schedule_details_sheet|showScheduleDetails(|presentation/schedule_details_sheet
start|data/work_session_repository|startScheduled(|data/work_session_repository
pause|data/work_session_repository|Future<WorkSession> pause(|data/work_session_repository
resume|data/work_session_repository|Future<WorkSession> resume(|data/work_session_repository
finish|data/work_session_repository|finishScheduledOccurrence(|data/work_session_repository
correct|data/work_session_repository|correctScheduledFinish(|data/work_session_repository
session|data/work_session_repository|getForOccurrence(|data/work_session_repository
tracked|domain/tracked_roster|class TrackedRoster|application/tracked_roster
timeline|presentation/widgets/work_timeline|class WorkTimeline|presentation/split_continue
sync|application/dependencies|final widgetSnapshotSyncProvider|platform/widget_snapshot
reminders|application/dependencies|final localReminderSyncProvider|platform/local_reminder_service
snapshot|platform/widget_snapshot|'schemaVersion': 8|platform/widget_snapshot
publish|platform/widget_snapshot_publisher|class WidgetSnapshotPublisher|platform/widget_snapshot
widget|android:app/src/main/kotlin/app/shiftstudy/mobile/ScheduleWidgetProvider.kt|class ScheduleWidgetProvider|platform/widget_provider_families
queue|platform/local_reminders|class ReminderPlanner|application/reminder_planner
alarms|platform/local_reminders|class LocalReminderService|platform/local_reminder_service
refill|platform/reminder_refill|runReminderRefill()|application/reminder_refill_window
directory|presentation/screens/work_code_legend_page|Widget _scheduleVariantDetails(|presentation/assignment_role
assignment|data/roster_grid_import|RosterAssociationReview sharedAssignmentsForCell(|data/shared_roster_assignments
merge|presentation/screens/schedule_import_page|List<RosterAssociation> _mergeEvidence(|data/roster_association_storage
roles|domain/roster_association|class AssignmentRole|presentation/assignment_role
evidence|domain/work_occurrence_coworkers|bool belongsTo(|data/roster_association_storage
team|presentation/widgets/roster_team|factory RosterTeam.forShift(|presentation/roster_association_ui
facts|application/hour_facts|List<HourFact> buildHourFacts(|application/hour_facts
profile|domain/pay_profile|class PayProfile|presentation/pay_profile_editor
assign|data/pay_profile_repository|Future<void> assign(|data/pay_profile_repository
estimate|application/pay_estimate|List<PayEstimate> projectPay(|application/pay_estimate
hours|presentation/screens/work_hours_page|class WorkHoursPage|presentation/work_hours_page
reconcile|presentation/screens/hour_reconciliation_page|class HourReconciliationPage|presentation/hour_reconciliation_page
enter|presentation/screens/hour_entry_page|class HourEntryPage|presentation/hour_entry_page
line|domain/hour_evidence|class HourLine|domain/hour_evidence
compare|domain/hour_comparison|class HourComparison|domain/hour_comparison
review|domain/hour_evidence|class HourReview|domain/hour_comparison
doc|data/hour_evidence_repository|Future<void> save(|data/hour_evidence_repository
backup|presentation/screens/backup_restore_page|class BackupRestorePage|presentation/backup_restore_page
encode|data/schedule_backup_restore_service|createBackup(|data/schedule_backup_restore
decode|data/schedule_backup|Future<ScheduleBackup> decode(|data/schedule_backup
links|data/schedule_backup_restore_service|Future<void> linkMissingEmployers(|data/employer_link_recovery
restore|data/schedule_backup_restore_service|Future<ScheduleRestoreResult> restore(|data/schedule_backup_restore
reset|presentation/screens/backup_restore_page|Future<void> _resetAppData()|presentation/backup_restore_page
db|data/schedule_database|int get schemaVersion|data/schedule_repository
conflict|domain/schedule_engine|ScheduleAnalysis analyze(|domain/schedule_engine
explain|presentation/widgets/calendar_conflict_summary|class ConflictSummaryPanel|presentation/calendar_conflict_summary
weather|data/weather_repository|class WeatherRepository|data/weather_repository
direct|android:app/src/main/AndroidManifest.xml|REQUEST_INSTALL_PACKAGES|data/android_update_service
privacy|presentation/screens/security_privacy_page|class SecurityPrivacyPage|presentation/security_privacy_page
"""
# Additional storage and Android paths behind a visible step.
NATIVE = "app/android/app/src/"
EXTRA = {
    "04.C4": (
        NATIVE + "main/kotlin/app/shiftstudy/mobile/ScheduledNotificationRecoveryReceiver.kt",
        NATIVE + "test/kotlin/app/shiftstudy/mobile/ScheduledNotificationRecoveryTest.kt",
    ),
    "05.B4": ("app/lib/data/schedule_repository.dart", "app/test/data/installed_roster_upgrade_test.dart"),
    "08.A3": (
        NATIVE + "main/kotlin/app/shiftstudy/mobile/PendingBackupSaveStore.kt",
        NATIVE + "test/kotlin/app/shiftstudy/mobile/PendingBackupSaveStoreTest.kt",
    ),
}

# Page tuple = title, introduction, guardrail, diagram, edges.
# Nodes: grid position, visual type, source key, optional drill-down page, title and body.
# Edges: two grid areas, '-' for action, '~' for read/proposed and optional branch label.
PAGES = [
("Choose a planner mode", "Open any visible tab directly. Mode controls which destinations appear, while existing records stay on the device.",
 "Changing mode never moves a shift, class or plan into a different record.",
"""
A1 a mode 0 Choose a mode|Work, School, both or Personal planner. Return to setup to change the choice.
B1 q mode 0 Is a mode saved?|Open the app and read the saved preferences.
C1 s shell 0 Keep planner settings|Load the saved mode, appearance and display preferences.
A2 a today 9 Today|See the next event or an active shift. Open a row to inspect it.
B2 r shell 0 Main navigation|Today, Calendar and More are available in every mode.
C2 a week 9 Calendar|Browse dates and select an occurrence. Inspect conflicts where available.
A3 a work 3 Work|Work or mixed mode. Open shifts, hours and the Work Directory.
B3 a study 9 Study|School or mixed mode. Open classes, deadlines and exams.
C3 a plans 9 Personal plans|Personal mode. Open a commitment or start a new plan.
A4 r detail 2 Open an existing record|Read details by item and date. Back returns to the originating tab.
B4 a shell 8 More|Open setup, import or backup tools. Return to the active planner afterward.
C4 a editor 2 Add an event|Choose the event type and dates. A draft waits for Save.
""","B1-A1:No B1~C1:Yes A1-B2 C1~B2 B2-A2 B2-C2 B2-A3 B2-B3 B2-C3 A3-A4 C3-C4 B2-B4"),
("Save one occurrence safely", "Create, import and edit share the same local schedule. The item ID and civil date identify one occurrence, including split blocks.",
 "Opening details does not change the shift. An unsuccessful save must keep the prior facts available.",
"""
A1 a editor 0 Add or edit|Choose dates, times, category and the available recurrence options.
B1 a import 5 Smart Import|Choose a local file, inspect the source, then review the selected row.
C1 w import 0 Cancel or correct|Back out of processing or fix a draft. Check the review before saving.
A2 w editor 0 Return to the draft|Fix missing fields, ambiguous times or overlapping blocks. Cancel to leave.
B2 q commit 0 Valid and confirmed?|Check scope and protected sessions. Import also checks for stale records.
C2 r assignment 5 Check roster links|Inspect the applicable definition and any ambiguous worker assignments.
A3 w save 0 Save failed|Keep prior records. Resolve the cause and retry from review.
B3 q save 0 Did the write succeed?|The repository validates the write. Roster import commits its linked rows together.
C3 s commit 4 Committed schedule|Retain item and occurrence identity. Refresh views and native outputs.
A4 a start 3 Track a shift|Start, pause, resume or finish a real session. Corrections use explicit actions.
B4 r detail 0 Read occurrence details|Today, Calendar and Work open the same saved item and occurrence date.
C4 r team 5 Inspect references|Read roster links, or open Hours for the time breakdown on page 06.
""","A1-B2:Validate B1-C1:Cancel B1-B2:Review B1~C2 C2~B2 A2-A1:Edit B2-A2:No B2-B3:Yes B3-A3:No A3-A2:Retry B3-C3:Yes C3~B4 B4-A4 B4~C4"),
("Track a split shift", "A gap in the roster never proves a pause. The timer records actual intervals independently of the planned blocks.",
 "An open interval stays provisional. A manually logged extra does not add a second copy of tracked time.",
"""
A1 a start 0 Open the occurrence|Choose whether to track actual time or record completion without a timer.
B1 s session 0 Active session|Keep the actual start. Reopen by item and date after returning to the app.
C1 s pause 0 Pause and resume|Pause when work stops. Resume to start the next actual interval.
A2 r detail 0 Completion only|Untracked hours stay estimated. If the marker precedes the shift, check the date and prior correction.
B2 q tracked 0 Did you pause?|Keep tracking through a roster gap if still working. At finish, count time outside planned blocks separately.
C2 r tracked 0 Exclude the pause|Pause when you stop. Resume when work restarts, or finish if you are done.
A3 w correct 0 Correct an error|Review the start or finish. Save a correction to recalculate, or cancel to keep the recorded times.
B3 s finish 4 Finish tracking|Save actual intervals and completion together. Keep the roster intact.
C3 r facts 6 Read the timeline|Split worked minutes into inside and outside the roster. Show planned time separately.
""","A1-B1:Start A1-A2:Untimed B1-C1:Pause C1-B1:Resume C1~C2 B1~B2 B2-C2:Yes B2-B3:No C2-B3:Finish B3-A3:Edit B3~C3"),

("Refresh three paths after a save", "One committed record feeds the app, widgets and reminders. Android schedules and redraws on its own timetable.",
 "A native refresh failure cannot undo a successful save. A queued reminder does not establish delivery.",
"""
A1 w save 2 Save failed|Return to the draft and retain prior facts. Do not publish a partial change.
B1 q save 0 Commit succeeded?|Wait for the repository result before reporting success.
C1 s db 0 Stored facts|Drift and SQLite hold the saved state. App and Android refresh independently.
A2 r facts 0 App views|Recompute from current IDs. Preserve pending and unknown quantities.
B2 q sync 0 All four inputs ready?|Items, preferences, sessions and overtime adjustments must be available.
C2 r reminders 0 Reminder inputs|Read the same four inputs. Recheck blocked plans on resume or after a change.
A3 r detail 2 Refresh visible records|Today, Calendar, Work and Study open the current occurrence and its details.
B3 n snapshot 0 Widget snapshot v8|Publish a complete derived snapshot with its generation time and next changes.
C3 q alarms 0 Eligible and permitted?|Check timing, completion and permissions. Skip blocked or obsolete reminders.
A4 w publish 0 Defer widget refresh|When an input is missing, retain the prior snapshot. Rebuild when data returns.
B4 n widget 0 Request launcher redraw|If one update fails, try the other widgets and the next refresh. Taps can open the relevant app view.
C4 n refill 0 Queue and refill|Up to 60 in 32 days. If alarm restore fails, request one replan when permitted.
""","B1-A1:No B1-C1:Yes C1~C2 C1~B2 C1~A2 A2~A3 B2-B3:Yes B3-B4 C2~C3 C3-C4:Yes B2~A4:No C3-C2:No"),
("Explain a shared assignment", "Each link needs direct evidence within an employer and date. Different shift codes can share one reference without sharing every duty.",
 "Worker B can cover both operations. That does not connect A to C, count support as crew or change worked hours.",
"""
A1 a directory 0 Read the definition|Inspect the employer, code, dates, role, reference type and saved team.
B1 q assignment 0 Direct evidence?|Resolve the dated legend in the correct zone. Check teams, references and times.
C1 w assignment 2 Insufficient evidence|Time alone cannot confirm a link. Resolve conflicting definitions in review.
A2 r assignment 0 Confirmed|Both dated definitions explicitly assign the same reference on the same day.
B2 s merge 0 Save reviewed evidence|Preserve source row keys, direct shared references and prior reviewed links.
C2 r assignment 0 Probable or unresolved|Shared reference plus overlap can be probable. A code alone stays unresolved.
A3 r assignment 0 Worker A · code X|Only operation R1. A different start or end from Worker B is allowed.
B3 r assignment 0 Worker B · code Y|Covers R1 and R2. Keep one personal shift even with several operations.
C3 r assignment 0 Worker C · code Z|Only operation R2. No common assignment with Worker A.
A4 r roles 0 Shared support|A technician can cover multiple operations. Availability is unknown.
B4 r team 2 Directory and Shift detail|On open, recover missing links for corrected cells. Keep cleared lists and history.
C4 r roles 0 Supervisory role|A reporting label describes a role. It cannot identify an individual supervisor.
""","A1~B1 B1-C1:No B1~A2:Explicit B1~C2:Typical A2-B2 C2-B2:Review B2~B3 B3~A3:R1 B3~C3:R2 B3~B4 A4~B4 C4~B4"),
("Keep estimates separate from time", "A worker can use ordinary time tracking without a pay profile. Only an explicitly selected revision can supply optional estimates.",
 "Example with a selected multiplier of 2. Five actual hours and five base hours produce ten equivalent hours.",
"""
A1 s session 3 Recorded work|Read the session, actual pauses and the linked occurrence. Retain the raw facts.
B1 r facts 0 Build hour facts|Resolve planned time, tracked work, adjustments and pending quantities.
C1 r tracked 3 Partition the time|Use the union of roster blocks. Exclude gaps unless someone actually worked.
A2 r hours 0 Keep ordinary tracking|Show existing hours and any untracked estimate. Do not assume a new rule.
B2 q assign 0 Selected revision applies?|Check explicit assignment, employer, effective date and the saved revision.
C2 a profile 0 Configure a profile|Choose rules, currency and evidence. Preview before prospective activation.
A3 w estimate 0 Incomplete estimate|Keep known values. Explain missing break evidence, conflicts or pending rules.
B3 q estimate 0 Can rules be combined?|Use only configured credit, thresholds, call-out terms and rate precedence.
C3 r estimate 0 Derive the estimate|Keep payable base, weighted time, premium and allowance amounts distinct.
A4 r facts 0 Preserve unknowns|Missing quantities stay unknown. A provisional rule remains an estimate.
B4 r hours 0 Inspect Hours|Read the worked timeline and any optional estimate. Revisit the input if needed.
C4 a reconcile 7 Compare evidence|Open an independent manual record or statement for the same scope.
""","A1~B1 C1~B1 B1~B2 C2-B2 B2~A2:No B2~B3:Yes B3~A3:No B3~C3:Yes A3~A4 A2~A4 A4~B4 C3~B4 B4-C4"),
("Compare evidence without adding work", "Line-by-line reconciliation is optional. Statements are user-entered evidence, with no connection to an employer system.",
 "A difference is a question to investigate. Keep the prior reviewed values when a source or rule revision changes.",
"""
A1 r facts 6 Calculated reference|Read the applicable time facts, estimates and revision. Leave pending values open.
B1 a reconcile 0 Choose comparison scope|Select the employer and covered dates. Keep the statement date separate.
C1 a enter 0 Record evidence|Enter an instruction, a personal note or statement lines. Preserve precision.
A2 w compare 0 Cannot compare|Keep blanks distinct from zero. Link the row explicitly or leave it unmatched.
B2 q compare 0 Same scope and unit?|Check explicit links, category, dimension and dates. Never infer identity from time.
C2 s doc 0 Save the evidence|Control duplicate or overlapping statements. Keep correction revisions.
A3 r compare 0 Matched|An exact zero means agreement only for these quantities and this scope.
B3 q compare 0 Different quantities?|Subtract the selected reference from the statement. Compare manual separately.
C3 w compare 0 Inspect the difference|Check unit, period and source. Never add parent totals to component lines.
A4 a correct 3 Correct work separately|If needed, leave review and open the shift itself. No comparison changes a work record.
B4 s review 0 Keep a review snapshot|Store reviewed values and the user’s note. A new review is an explicit action.
C4 w reconcile 0 Changed since review|When the inputs change, inspect the old and current values before reviewing again.
""","B1~A1 B1-C1 A1~B2 C1-C2 C2~B2 B2-A2:No B2~B3:Yes B3~A3:No B3~C3:Yes A3-B4 C3-B4 B4~C4 B4~A4:Check"),
("Protect, restore or reset", "Backup, restore and reset are separate operations. Read each column top to bottom and use only the action you intended.",
 "Settings stay outside the encrypted schedule file. After restore, check local preferences and work rules.",
"""
A1 a backup 0 Create a backup|Choose a passphrase. Keep it private and separate from the file.
B1 a backup 0 Restore a backup|Pick the encrypted file and enter its passphrase locally.
C1 w reset 0 Reset local data|This destructive path is independent of backup and restore. Review the warning.
A2 s encode 0 Encode saved records|Include linked work, evidence, profiles and supported roster history.
B2 q decode 0 Valid and supported?|Check the passphrase, version and links. An invalid backup leaves local data intact.
C2 q reset 0 Confirm reset explicitly?|Use the dedicated confirmation dialog. Cancel to keep schedules and settings.
A3 q backup 0 Did the file save?|Check pending data before writing. Reject damage or cancellation. Wait for success.
B3 q links 0 Confirm the scope?|Choose merge, replace or eligible employer links only. Review the shifts or cancel to keep local records.
C3 s reset 0 Reset the local database|After confirmation, clear schedules and app settings on this device.
A4 r backup 0 File saved|Report success only after a completed write. On failure, choose a destination again.
B4 s restore 4 Apply in one transaction|Recheck selected links. Preserve local hours in link mode. On failure, roll back and review again.
C4 a mode 1 Return to setup|Following a successful reset, choose a mode again. Handle an error before retrying.
""","A1-A2 A2-A3 A3-A4:Yes A3-A1:No B1-B2 B2-B3:Yes B2-B1:No B3-B4:Yes B3-B1:No C1-C2 C2-C3:Yes C2-C1:No C3-C4:Success"),
("See commitments together", "Calendar reads work, academic and personal commitments in the selected mode. Only an explicit edit can change a record.",
 "A deadline can be important without occupying a timed interval. No conflict or suggestion changes the schedule automatically.",
"""
A1 s work 0 Work|Read shifts and call-outs, including split intervals and overnight spans.
B1 s study 0 Study|Read classes, exams and deadlines. Keep date-only events distinct.
C1 s plans 0 Personal plans|Use the saved date, category and times of each commitment.
A2 r today 1 Today and Calendar|Display the relevant dates and rows. Return to the active tab after inspection.
B2 r engine 0 Expand occurrences|Resolve recurrence, exceptions, local dates and zones in the requested range.
C2 w conflict 0 Time unresolved|Check ambiguous or missing civil times. Do not silently choose an offset.
A3 r week 0 No timed conflict|Continue browsing. An adjacent interval is not overlapping work.
B3 q conflict 0 Timed overlap?|Compare resolved intervals. An actual intersection is needed for a conflict.
C3 r explain 0 Inspect the overlap|Review affected commitments. Keep both records or choose a separate edit.
A4 f conflict 0 Proposed buffers|Travel, preparation time and free-window suggestions need separate approval.
B4 a editor 2 Review a change|Edit the intended item. Cancel returns to the saved schedule without a change.
C4 s save 4 Confirm and save|Only a successful save changes the record. Recompute the visible schedule.
""","A1~B2 B1~B2 C1~B2 B2~A2 B2~C2:Issue B2~B3 B3~A3:No B3~C3:Yes C3-B4:Edit B4-C4:Save A3~A4:Future"),
("Keep the planner available offline", "Appointments, tracked work and saved evidence stay local. Optional network results and Android services have separate failure paths.",
 "Only the direct distribution path is represented here. No Play upload, new account, payment or service activation is authorized.",
"""
A1 a shell 1 Open or resume|Load local preferences and return to the active planner.
B1 s db 0 Local repositories|SQLite schema 35 holds saved facts. Derived results can be rebuilt.
C1 r facts 6 Offline planner|Read records and tracked hours without waiting for an external service.
A2 n weather 0 Optional weather|Use a selected place or permitted approximate location. Updates may fail.
B2 q weather 0 Current result available?|Check the optional weather result. Leave scheduling independent.
C2 r today 1 Show current conditions|Render the latest available forecast and its freshness on Today.
A3 n alarms 4 Android services|Permission and OS limits can delay an alarm or widget. Recheck the local state.
B3 w weather 0 Unavailable or stale|Retain the planner. Review location access, choose a fixed place or retry.
C3 a backup 8 Local recovery|For record recovery, inspect an encrypted backup. Never auto-reset on an error.
A4 n direct 0 Direct distribution|The Android manifest includes installer access. A Play build needs isolation.
B4 f direct 0 Play readiness gate|Require a separate manifest, signing continuity, upgrade and device evidence.
C4 f privacy 0 Separate decisions|Sync, collaboration, wearables, AI and paid features remain outside this release.
""","A1-B1 B1~C1 B1~B2 A2~B2 B2~C2:Yes B2~B3:No A1~A2 A1~A3 C1-C3:Help A4~B4:Future B4~C4:Future"),
]


# Coordinates in PDF points, measured down from top left.
W, H, M, BW, BH = 1200, 864, 44, 328, 109
NAV = ["Planner", "Records", "Tracking", "Refresh", "People", "Estimates", "Compare", "Recovery", "Calendar", "Offline"]
INK, BLUE, SOFT, SLATE, BORDER = "#112A48", "#1558C9", "#F1F5FB", "#41556B", "#C6D4E4"
TYPES = {
    'a': ("Action", BLUE, "#F1F6FF"),
    'q': ("Decision", "#77409D", "#F7F2FC"),
    's': ("Stored", "#006454", "#ECF8F5"),
    'r': ("Derived", "#335878", "#F5F8FB"),
    'n': ("Platform", "#135C86", "#EAF6FE"),
    'w': ("Review", "#98430C", "#FFF5E9"),
    'f': ("Proposed", "#575668", "#F6F5F9"),
}
ROWS = [
    ("Live during gap", 304, 180, 124, 120, 300),
    ("Finish without pause", 510, 360, 150, 180, 540),
    ("Pause entire gap", 360, 360, 0, 0, 360),
    ("Pause 60 min of gap", 450, 360, 90, 120, 480),
]
def validate_inputs():
    index = {}
    for item in INDEX.strip().splitlines():
        key, filename, anchor, test = item.split("|")
        src = ("app/android/" + filename[8:] if filename.startswith("android:")
               else f"app/lib/{filename}.dart")
        code = (ROOT/src).read_text(encoding="utf-8").splitlines()
        line = next((n for n, s in enumerate(code,1) if anchor in s), None)
        assert line, (src, anchor)
        test = "app/test/" + test + "_test.dart"
        assert (ROOT/test).is_file(), test
        index[key] = src, line, test
    for label, actual, inside, outside, extra, base in ROWS:
        assert 0 <= inside <= 360 and actual == inside + outside
        assert extra == (outside//60 + int(outside%60 >= 21))*60
        assert base == inside + extra, label
    return index

def nodes(pg):
    result = {}
    for record in PAGES[pg-1][3].strip().splitlines():
        key, kind, anchor, jump, text = record.split(" ",4)
        title, body = text.split("|")
        assert key not in result and 0 <= int(jump) <= 10
        result[key] = kind, anchor, int(jump), title, body
    return result

def rect(key):
    x = M + (ord(key[0])-65)*392
    y = 179+(int(key[1])-1)*145
    assert x+BW <= W-M and y+BH <= H-138
    return (x,y)

def measure(s, font, size):
    return pdfmetrics.stringWidth(s, font, size)

def text(x,y,s,size=13,font='Regular',color=INK,width=0,align='left'):
    span=measure(s,font,size)
    assert not width or span <= width+.1, f'{page} {span:.1f}/{width} {s}'
    if align=='right': x-=span
    if align=='center': x-=span/2
    assert x>=0 and x+span<=W and size<=y<H-2, (x,y,s)
    c.setFillColor(HexColor(color))
    c.setFont(font,size)
    c.drawString(x,H-y,s)

def box(x,y,w,h,fill,r=0,border=None,dash=False):
    c.saveState()
    c.setFillColor(HexColor(fill))
    if border:
        c.setStrokeColor(HexColor(border))
        c.setLineWidth(1)
    if dash:c.setDash(4,3)
    c.roundRect(x,H-y-h,w,h,r,fill=1,stroke=int(bool(border)))
    c.restoreState()

def segment(points,color=BORDER,weight=1,dash=False):
    c.saveState()
    c.setStrokeColor(HexColor(color))
    c.setLineWidth(weight)
    if dash:c.setDash(4,3)
    p=c.beginPath()
    p.moveTo(points[0][0],H-points[0][1])
    for x,y in points[1:]:p.lineTo(x,H-y)
    c.drawPath(p,stroke=1,fill=0)
    c.restoreState()

def diamond(x,y,r,color):
    c.setFillColor(HexColor(color))
    p=c.beginPath()
    p.moveTo(x,H-y+r)
    for dx,dy in [(r,0),(0,r),(-r,0)]:p.lineTo(x+dx,H-y-dy)
    p.close()
    c.drawPath(p,fill=1,stroke=0)

def link(x,y,w,h,n):
    c.linkRect(f'Page {n} · {NAV[n-1]}',f'page{n}',(x,H-y-h,x+w,H-y),relative=0,thickness=0)

def lines_for(s,width):
    a=['']
    for word in s.split():
        line=(a[-1]+' '+word).strip()
        if measure(line,'Regular',13)>width:a.append(word)
        else:a[-1]=line
    assert len(a)<=3,(page,a)
    return a

def node(id,kind,jump,title,body):
    x,y=rect(id)
    label,color,background=TYPES[kind]
    box(x,y,BW,BH,background,8,BORDER,kind=='f')
    if kind=='q':diamond(x+19,y+17,5,color)
    else:box(x+15,y+13,8,8,color,2)
    text(x+31,y+21,f'{page:02}.{id}   {label.upper()}',10,'Bold',color)
    if jump:
        text(x+BW-15,y+21,f'{NAV[jump-1]}  {jump:02}  ›',10.5,'Bold',BLUE,112,'right')
        link(x+BW-128,y+2,126,30,jump)
    text(x+15,y+44,title,16.4,'Semibold',INK,BW-30)
    for i,line in enumerate(lines_for(body,BW-30)):
        yy=y+63+i*16
        assert yy+5<y+BH
        text(x+15,yy,line,13,'Regular',SLATE,BW-30)

def draw_edges(records, diagram):
    paths=[]
    for spec in records.split():
        pair,_,label=spec.partition(':')
        a,b=pair[:2],pair[3:]
        assert a in diagram and b in diagram and pair[2] in '-~'
        dashed=pair[2]=='~'
        x,y=rect(a)
        u,v=rect(b)
        if (page,pair) in {(8,'B2-B1'),(8,'B3-B1'),(4,'C3-C2'),(8,'A3-A1'),(8,'C2-C1'),(10,'C1-C3'),(10,'A1~A3'),(6,'A2~A4')}:
            # Retry routes use independent left/right gutters and never cross a node.
            left=pair[0]=='A' or pair=='B2-B1'
            edge=x if left else x+BW
            margin=-24 if left else 24
            d=-1 if left else 1
            route=[(edge+d,y+BH/2),(edge+margin,y+BH/2),
                   (edge+margin,v+BH/2),(edge+d*2,v+BH/2)]
        elif page==4 and pair=='B2~A4':
            route=[(x+40,y+BH+1),(x+40,y+BH+18),(404,y+BH+18),(404,v+BH/2),(u+BW+2,v+BH/2)]
        elif page==1 and pair=='B2-B4':
            route=[(x+BW/2+96,y+BH+1),(x+BW/2+96,y+BH+18),
                   (796,y+BH+18),(796,v+BH/2),(u+BW+2,v+BH/2)]
        elif y==v:
            s=1 if u>x else -1
            offset=-s*16 if page==3 and pair in {'B1-C1','C1-B1'} else 0
            route=[(x+BW/2+s*(BW/2+1),y+BH/2+offset),(u+BW/2-s*(BW/2+2),v+BH/2+offset)]
        elif x==u:
            s=1 if v>y else -1
            route=[(x+BW/2,y+BH/2+s*(BH/2+1)),(u+BW/2,v+BH/2-s*(BH/2+2))]
        else:
            assert v-y==145
            s=1 if u>x else -1
            start=x+BW/2+s*96
            end=u+BW/2-s*96
            mid=(v+y+BH)/2
            route=[(start,y+BH+1),(start,mid),(end,mid),(end,v-2)]
        for (x1,y1),(x2,y2) in zip(route,route[1:]):
            assert x1==x2 or y1==y2
            for id in diagram:
                nx,ny=rect(id)
                assert (max(x1,x2)<=nx or min(x1,x2)>=nx+BW or
                        max(y1,y2)<=ny or min(y1,y2)>=ny+BH), (page,pair,id)
        paths.append((route,label,dashed))
    for id,content in diagram.items():
        if content[0]=='q':
            choices=[s for s in records.split() if s.startswith(id) and ':' in s]
            assert len(choices)>=2,(page,id,'missing decision branch')
    for points,label,dashed in paths:
        color=SLATE if dashed else BLUE
        segment(points,color,1.5,dashed)
        (x1,y1),(x2,y2)=points[-2:]
        d=hypot(x2-x1,y2-y1)
        dx,dy=(x2-x1)/d,(y2-y1)/d
        segment([(x2-6*dx-4*dy,y2-6*dy+4*dx),(x2,y2),
                 (x2-6*dx+4*dy,y2-6*dy-4*dx)],color,1.6)
        if label:
            (x1,y1),(x2,y2)=points[(len(points)-2)//2:][:2]
            x,y=(x1+x2)/2,(y1+y2)/2
            w=measure(label,'Semibold',10.5)+8
            if x1!=x2:assert w<=abs(x2-x1)-10,(page,label,w)
            for id in diagram:
                nx,ny=rect(id)
                assert x+w/2<=nx or x-w/2>=nx+BW or y+8<=ny or y-8>=ny+BH, (id,label)
            box(x-w/2,y-8,w,16,"#FFFFFF",3)
            text(x,y+3.5,label,10.5,'Semibold',color,align='center')

def header(title,sub):
    c.bookmarkPage(f'page{page}')
    c.addOutlineEntry(f'{page:02}   {title}',f'page{page}')
    text(M,39,"Study",24,'Brand')
    text(M+measure("Study","Brand",24),39,"Shift",24,'Brand',BLUE)
    text(206,37,'APPLICATION FLOW     /     ANDROID AND SHARED CODE',11,'Semibold',SLATE)
    text(W-M,38,f'{page:02}   /   10',15,'Bold',BLUE,align='right')
    for n,word in enumerate(NAV,1):
        x=M+(n-1)*111.2
        if page==n:box(x,56,106,29,BLUE,5)
        text(x+53,75,f'{n:02}  {word}',11.6,'Semibold','#FFFFFF' if page==n else SLATE,102,'center')
        link(x,54,106,33,n)
    segment([(M,94),(W-M,94)])
    text(M,129,title,27,'Bold',width=W-2*M)
    text(M,153,sub,14,'Regular',SLATE,W-2*M)

def footer(note,revision):
    box(M,741,W-2*M,37,"#EAF2FF",6)
    text(M+13,765,'KEY POINT',11,'Bold',BLUE)
    text(M+100,765,note,13,'Semibold',INK,W-2*M-114)
    x=M
    for k,(name,col,_) in TYPES.items():
        if k=='q':diamond(x+5,800,5,col)
        else:box(x,796,9,9,col,2)
        text(x+16,804,name,11,'Semibold',col)
        x+=measure(name,'Semibold',11)+37
    for xx,label,dash in [(752,"Action or result",False),(919,"Read, link or proposal",True)]:
        segment([(xx,800),(xx+32,800)],SLATE if dash else BLUE,1.5,dash)
        text(xx+42,804,label,11,'Semibold',SLATE)
    segment([(M,817),(W-M,817)])
    text(M,841,f'Source   /   {revision}     •     Android Review 0.5.0 +62277 reference',11,'Semibold',SLATE,650)
    text(W-M,841,'Source map only    /    Runtime and release acceptance remain separate',11,'Regular',SLATE,450,'right')

def table():
    y=599
    text(M,y,'Split-shift example   /   minutes',14,'Bold')
    text(W-M,y,'Synthetic • selected 21-minute remainder rule • 360 planned minutes • tracked_roster_test.dart',11.5,'Regular',SLATE,785,'right')
    labels=['Scenario','Worked','Inside roster','Outside roster','Extra credit','Payable base']
    for i,row in enumerate([labels,*ROWS]):
        yy=y+8+i*24
        box(M,yy,W-2*M,24,INK if not i else SOFT if i%2 else '#FFFFFF')
        for j,(x,item) in enumerate(zip([58,425,592,766,941,1139],row)):
            text(x,yy+17,str(item),12.5,'Semibold' if not i or j==5 else 'Regular',
                 '#FFFFFF' if not i else INK,260 if not j else 145,'left' if not j else 'right')

def run(args):
    global c,page
    index=validate_inputs()
    for font,name in [('Regular','segoeui'),('Semibold','seguisb'),('Bold','segoeuib'),('Brand','segoeuiz')]:
        pdfmetrics.registerFont(TTFont(font,str(args.fonts/(name+'.ttf'))))
    trace=['## Integrated application flow trace', '', f'Source revision **{args.revision}**. Android Review 0.5.0 +62277 is a reference build. Each test link identifies related coverage only. See [Android observations](ROUTE_COVERAGE_MATRIX.md) for tested paths. No runtime or release pass is implied. Proposed nodes link to the current boundary, without claiming implementation.', '']
    c=canvas.Canvas(str(OUT),pagesize=(W,H),pageCompression=1,invariant=1)
    c.setTitle('StudyShift | Integrated application flow')
    c.setAuthor('StudyShift')
    c.setSubject(args.revision)
    for page,(title,sub,note,_,edges) in enumerate(PAGES,1):
        header(title,sub)
        diagram=nodes(page)
        draw_edges(edges,diagram)
        trace.extend([f'### [{page:02} · {title}]({OUT.name}#page={page})','','| Node | Step | Conditions and result | Source | Related test | Status |','|---|---|---|---|---|---|'])
        for id,(kind,anchor,jump,name,body) in diagram.items():
            node(id,kind,jump,name,body)
            source,ln,test=index[anchor]
            status={'f':'Proposed only','n':'Platform · runtime open'}.get(kind,'Source · '+TYPES[kind][0])
            related=f'[{Path(test).stem}](../{test})' if kind!='f' else 'No feature test'
            sources=f'[{Path(source).name} L{ln}](../{source}#L{ln})'
            if extra := EXTRA.get(f'{page:02}.{id}'):
                src,check=extra
                assert (ROOT/src).is_file() and (ROOT/check).is_file()
                sources+=f' · [{Path(src).name}](../{src})'
                related+=f' · [{Path(check).stem}](../{check})'
            trace.append(f'| {page:02}.{id} | {name} | {body} | {sources} | {related} | {status} |')
        if page==3:
            table()
            trace.extend(['','Synthetic minutes. Worked = inside + outside. Payable base = inside + credited outside. All four fixtures are in [tracked_roster_test.dart](../app/test/application/tracked_roster_test.dart). The generator also checks all four totals independently.', '', '| Scenario | Worked | Inside | Outside | Credited outside | Payable |','|---|---|---|---|---|---|'])
            trace.extend('| '+' | '.join(map(str,row))+' |' for row in ROWS)
        trace.extend(['','**Routes**',''])
        for edge in edges.split():
            pair,_,caption=edge.partition(':')
            relation='Read or proposal' if '~' in pair else 'Action or result'
            detail=' · '+caption if caption else ''
            trace.append(f'- {page:02}.{pair[:2]} → {page:02}.{pair[3:]} · {relation}{detail}')
        trace.append('')
        footer(note,args.revision)
        c.showPage()
    c.save()
    pdf=PdfReader(OUT)
    assert len(pdf.pages)==10 and len(pdf.outline)==10
    for n,p in enumerate(pdf.pages,1):
        content=p.extract_text()
        assert all(f'{n:02}.{id}' in content for id in nodes(n))
        assert len(p['/Annots'])>=10
    if args.trace:
        result='\n'.join(trace)+'\n'
        if args.trace=='-':
            sys.stdout.reconfigure(encoding="utf-8")
            sys.stdout.write(result)
        else:
            path=Path(args.trace)
            if path.suffix.lower()!='.md' or path.exists():
                raise ValueError("Use a new .md path, or --trace - for stdout.")
            path.write_text(result,encoding='utf-8')
    print(f'10 pages, {sum(len(nodes(i)) for i in range(1,11))} trace nodes, {sum(len(p["/Annots"]) for p in pdf.pages)} links, {OUT.stat().st_size} bytes',file=sys.stderr)

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--revision',default=DEFAULT)
    parser.add_argument('--trace',metavar='PATH',help='New Markdown file or - for stdout')
    parser.add_argument('--fonts',type=Path,default=Path('C:/Windows/Fonts'))
    run(parser.parse_args())
