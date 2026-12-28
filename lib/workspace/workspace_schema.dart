import 'workspace_delta_journal.dart';
import 'dart:math';
import 'package:sqflite_sqlcipher/sqflite.dart' show DatabaseExecutor, ConflictAlgorithm;

class WorkspaceSchema {
  WorkspaceSchema._();
  static const ownerMemberId='local-owner';
  static const scopedTables=['entries','dues','sms_sources','sms_source_rules',
    'sms_templates','sms_audit','sms_offers','sms_pending','financial_accounts',
    'account_payments','recurring_bills','monthly_budgets'];

  static Future<void> ensure(DatabaseExecutor db) async {
    final now=DateTime.now().toUtc().millisecondsSinceEpoch;
    final workspaceId=await _personal(db,now);
    await _createMembershipTables(db);
    await WorkspaceDeltaJournal.ensureSchema(db);
    final deviceId=await _device(db,workspaceId,now);
    for(final table in scopedTables) {
      final exists=await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",[table]);
      if(exists.isEmpty) continue;
      final info=await db.rawQuery('PRAGMA table_info($table)');
      final columns=info.map((r)=>r['name'] as String).toSet();
      Future<void> add(String name,String definition) async {
        if(columns.contains(name)) return;
        await db.execute('ALTER TABLE $table ADD COLUMN $name $definition');
        columns.add(name);
      }
      await add('workspace_id',"TEXT NOT NULL DEFAULT '$workspaceId'");
      await add('record_id','TEXT');
      await add('device_id',"TEXT NOT NULL DEFAULT '$deviceId'");
      await add('updated_at','INTEGER NOT NULL DEFAULT 0');
      await add('lamport_clock','INTEGER NOT NULL DEFAULT 0');
      await add('is_deleted','INTEGER NOT NULL DEFAULT 0 CHECK (is_deleted IN (0,1))');
      await add('created_by',"TEXT NOT NULL DEFAULT '$ownerMemberId'");

      final legacyRows=await db.rawQuery(
        "SELECT rowid FROM $table WHERE record_id IS NULL OR record_id='' OR updated_at=0");
      for(final item in legacyRows) {
        final rowId=item['rowid'];
        final found=await db.query(table,where:'rowid=?',whereArgs:[rowId],limit:1);
        if(found.isEmpty) continue;
        final row=found.first;
        final changes=<String,Object?>{};
        if(row['record_id']==null || row['record_id']=='') changes['record_id']=_uuid();
        if(row['workspace_id']==null || row['workspace_id']=='') changes['workspace_id']=workspaceId;
        if(row['device_id']==null || row['device_id']=='local-device') changes['device_id']=deviceId;
        if((row['updated_at'] as int? ?? 0)==0) {
          final oldTime=row['occurred_at'] ?? row['received_at'];
          changes['updated_at']=oldTime is int && oldTime>0 ? oldTime : now;
        }
        if(columns.contains('deleted')) changes['is_deleted']=row['deleted']==1 ? 1 : 0;
        if(changes.isNotEmpty) {
          await db.update(table,changes,where:'rowid=?',whereArgs:[rowId]);
        }
      }
      await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_${table}_workspace_record ON $table(workspace_id,record_id)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_${table}_workspace_clock ON $table(workspace_id,lamport_clock)');
      const uuidSql="lower(hex(randomblob(4))) || '-' || lower(hex(randomblob(2))) || '-4' || substr(lower(hex(randomblob(2))),2) || '-' || substr('89ab',abs(random())%4+1,1) || substr(lower(hex(randomblob(2))),2) || '-' || lower(hex(randomblob(6)))";
      await db.execute('''
        CREATE TRIGGER IF NOT EXISTS trg_${table}_metadata_insert
        AFTER INSERT ON $table
        WHEN NEW.record_id IS NULL OR NEW.record_id=''
        BEGIN
          UPDATE $table SET record_id=$uuidSql,
            updated_at=CASE WHEN NEW.updated_at=0
              THEN CAST(strftime('%s','now') AS INTEGER)*1000 ELSE NEW.updated_at END
          WHERE rowid=NEW.rowid;
        END
      ''');
      if(columns.contains('deleted')) {
        await db.execute('''
          CREATE TRIGGER IF NOT EXISTS trg_${table}_tombstone_update
          AFTER UPDATE OF deleted ON $table
          WHEN NEW.is_deleted != NEW.deleted
          BEGIN UPDATE $table SET is_deleted=NEW.deleted WHERE rowid=NEW.rowid; END
        ''');
      }

      // Legacy Store queries are not workspace-scoped yet. Enforce a
      // personal-only boundary in SQLite until every repository accepts a
      // validated workspace context.
      await db.execute('''
        CREATE TRIGGER IF NOT EXISTS trg_${table}_personal_insert
        BEFORE INSERT ON $table
        WHEN NEW.workspace_id != COALESCE((
          SELECT workspace_id FROM workspaces
          WHERE workspace_type='personal' AND status='active' LIMIT 1
        ), '')
        BEGIN
          SELECT RAISE(ABORT, 'workspace isolation: non-personal insert rejected');
        END
      ''');
      await db.execute('''
        CREATE TRIGGER IF NOT EXISTS trg_${table}_personal_update
        BEFORE UPDATE OF workspace_id ON $table
        WHEN NEW.workspace_id != COALESCE((
          SELECT workspace_id FROM workspaces
          WHERE workspace_type='personal' AND status='active' LIMIT 1
        ), '')
        BEGIN
          SELECT RAISE(ABORT, 'workspace isolation: workspace reassignment rejected');
        END
      ''');
    }
    await _assertPersonalWorkspaceOnly(db, workspaceId);
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspace_account_visibility (
        workspace_id TEXT NOT NULL,account_id TEXT NOT NULL,member_id TEXT NOT NULL,
        can_view INTEGER NOT NULL DEFAULT 1 CHECK(can_view IN (0,1)),
        can_edit INTEGER NOT NULL DEFAULT 0 CHECK(can_edit IN (0,1)),
        updated_at INTEGER NOT NULL,PRIMARY KEY(workspace_id,account_id,member_id))
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspace_migration_state (
        migration_key TEXT PRIMARY KEY,completed_at INTEGER NOT NULL,details TEXT NOT NULL DEFAULT '')
    ''');
    await db.insert('workspace_migration_state',{
      'migration_key':'workspace_metadata_v1','completed_at':now,
      'details':'Legacy local records assigned to private personal workspace.',
    },conflictAlgorithm:ConflictAlgorithm.ignore);
  }

  /// Fails closed while legacy Store queries remain unscoped. Only one
  /// active personal workspace is permitted in this database.
  static Future<void> _assertPersonalWorkspaceOnly(
    DatabaseExecutor db,
    String personalWorkspaceId,
  ) async {
    final activePersonal = await db.query(
      'workspaces',
      columns: ['workspace_id'],
      where: "workspace_type='personal' AND status='active'",
    );
    if (activePersonal.length != 1 ||
        activePersonal.single['workspace_id'] != personalWorkspaceId) {
      throw StateError(
        'Workspace isolation check failed: expected exactly one active personal workspace.',
      );
    }
    final nonPersonal = await db.rawQuery(
      "SELECT COUNT(*) AS count FROM workspaces WHERE workspace_type != 'personal' OR status != 'active'",
    );
    if ((nonPersonal.single['count'] as int) != 0) {
      throw StateError('Workspace isolation check failed: non-personal workspaces are present.');
    }
    for (final table in scopedTables) {
      final exists = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        [table],
      );
      if (exists.isEmpty) continue;
      final violations = await db.rawQuery(
        'SELECT COUNT(*) AS count FROM $table WHERE workspace_id IS NULL OR workspace_id != ?',
        [personalWorkspaceId],
      );
      if ((violations.single['count'] as int) != 0) {
        throw StateError(
          'Workspace isolation check failed: $table contains records outside the personal workspace.',
        );
      }
    }
  }

  static Future<String> _personal(DatabaseExecutor db,int now) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspaces (
        workspace_id TEXT PRIMARY KEY,
        workspace_type TEXT NOT NULL CHECK(workspace_type IN ('personal','family')),
        name TEXT NOT NULL,created_at INTEGER NOT NULL,updated_at INTEGER NOT NULL,
        key_version INTEGER NOT NULL DEFAULT 1 CHECK(key_version>=1),
        status TEXT NOT NULL DEFAULT 'active')
    ''');
    final rows=await db.query('workspaces',columns:['workspace_id'],
      where:"workspace_type='personal' AND status='active'",limit:1);
    if(rows.isNotEmpty) return rows.first['workspace_id'] as String;
    final id=_uuid();
    await db.insert('workspaces',{'workspace_id':id,'workspace_type':'personal',
      'name':'Personal','created_at':now,'updated_at':now,'key_version':1,'status':'active'});
    return id;
  }

  static Future<void> _createMembershipTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_workspaces_personal_only_insert
      BEFORE INSERT ON workspaces
      WHEN NEW.workspace_type != 'personal' OR NEW.status != 'active'
      BEGIN
        SELECT RAISE(ABORT, 'workspace isolation: family workspace activation is disabled');
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_workspaces_personal_only_update
      BEFORE UPDATE OF workspace_type, status ON workspaces
      WHEN NEW.workspace_type != 'personal' OR NEW.status != 'active'
      BEGIN
        SELECT RAISE(ABORT, 'workspace isolation: family workspace activation is disabled');
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS trg_workspaces_personal_no_delete
      BEFORE DELETE ON workspaces
      WHEN OLD.workspace_type = 'personal'
      BEGIN
        SELECT RAISE(ABORT, 'workspace isolation: personal workspace cannot be deleted');
      END
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspace_members (
        membership_id TEXT PRIMARY KEY,workspace_id TEXT NOT NULL,member_id TEXT NOT NULL,
        role TEXT NOT NULL CHECK(role IN ('OWNER','ADMIN','MEMBER','READ_ONLY')),
        status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('pending','active','revoked')),
        created_at INTEGER NOT NULL,updated_at INTEGER NOT NULL,UNIQUE(workspace_id,member_id))
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspace_enrollment_invitations (
        invitation_id TEXT PRIMARY KEY,
        workspace_id TEXT NOT NULL,
        created_by_device_id TEXT NOT NULL,
        offer_digest TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        expires_at INTEGER NOT NULL,
        status TEXT NOT NULL CHECK(status IN ('pending','consumed','revoked','expired')),
        accepted_by_device_id TEXT,
        consumed_at INTEGER,
        CHECK(expires_at > created_at),
        CHECK((status = 'consumed' AND accepted_by_device_id IS NOT NULL AND consumed_at IS NOT NULL)
          OR status != 'consumed')
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workspace_devices (
        device_id TEXT PRIMARY KEY,workspace_id TEXT NOT NULL,member_id TEXT NOT NULL,
        platform TEXT NOT NULL DEFAULT 'unknown',public_encryption_key TEXT NOT NULL DEFAULT '',
        public_signing_key TEXT NOT NULL DEFAULT '',key_protection TEXT NOT NULL DEFAULT 'not_assessed',
        created_at INTEGER NOT NULL,last_seen_at INTEGER NOT NULL,revoked_at INTEGER)
    ''');
  }

  static Future<String> _device(DatabaseExecutor db,String workspaceId,int now) async {
    await db.insert('workspace_members',{'membership_id':_uuid(),
      'workspace_id':workspaceId,'member_id':ownerMemberId,'role':'OWNER',
      'status':'active','created_at':now,'updated_at':now},
      conflictAlgorithm:ConflictAlgorithm.ignore);
    final rows=await db.query('workspace_devices',columns:['device_id'],
      where:'workspace_id=? AND member_id=? AND revoked_at IS NULL',
      whereArgs:[workspaceId,ownerMemberId],limit:1);
    if(rows.isNotEmpty) return rows.first['device_id'] as String;
    final id=_uuid();
    await db.insert('workspace_devices',{'device_id':id,'workspace_id':workspaceId,
      'member_id':ownerMemberId,'platform':'android','key_protection':'not_assessed',
      'created_at':now,'last_seen_at':now});
    return id;
  }

  static String _uuid() {
    final r=Random.secure();
    final b=List<int>.generate(16,(_)=>r.nextInt(256));
    b[6]=(b[6]&15)|64;b[8]=(b[8]&63)|128;
    final h=b.map((v)=>v.toRadixString(16).padLeft(2,'0')).join();
    return '${h.substring(0,8)}-${h.substring(8,12)}-${h.substring(12,16)}-${h.substring(16,20)}-${h.substring(20)}';
  }
}
