CREATE TABLE IF NOT EXISTS meeting_contexts (
    id BIGINT NOT NULL AUTO_INCREMENT,
    parent_id BIGINT,
    parent_scope BIGINT GENERATED ALWAYS AS (COALESCE(parent_id, 0)) STORED,
    name VARCHAR(255) NOT NULL,
    PRIMARY KEY (id),
    UNIQUE KEY meeting_contexts_sibling (parent_scope, name),
    KEY meeting_contexts_parent (parent_id),
    CONSTRAINT meeting_contexts_parent_fk FOREIGN KEY (parent_id) REFERENCES meeting_contexts (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS context_meeting_templates (
    context_id BIGINT NOT NULL,
    project VARCHAR(255) NOT NULL DEFAULT '',
    area VARCHAR(255) NOT NULL DEFAULT '',
    meeting_type VARCHAR(100) NOT NULL DEFAULT '',
    notes MEDIUMTEXT NOT NULL,
    PRIMARY KEY (context_id),
    CONSTRAINT context_meeting_templates_fk FOREIGN KEY (context_id) REFERENCES meeting_contexts (id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS meeting_views (
    id BIGINT NOT NULL AUTO_INCREMENT,
    name VARCHAR(100) NOT NULL,
    context_id BIGINT,
    project VARCHAR(255),
    status VARCHAR(100),
    view_options JSON,
    sort_field ENUM('date', 'title', 'context', 'project', 'status') NOT NULL DEFAULT 'date',
    sort_descending BOOLEAN NOT NULL DEFAULT TRUE,
    group_by_status BOOLEAN NOT NULL DEFAULT FALSE,
    PRIMARY KEY (id),
    UNIQUE KEY meeting_views_name (name),
    CONSTRAINT meeting_views_context_fk FOREIGN KEY (context_id) REFERENCES meeting_contexts (id)
) ENGINE=InnoDB;

INSERT INTO meeting_views (id, name) VALUES (1, 'Panoramica')
ON DUPLICATE KEY UPDATE id = meeting_views.id;

CREATE TABLE IF NOT EXISTS meetings (
    id BIGINT NOT NULL AUTO_INCREMENT,
    source_id VARCHAR(191),
    context_id BIGINT NOT NULL,
    meeting_date DATE NOT NULL,
    title VARCHAR(255) NOT NULL,
    project VARCHAR(255) NOT NULL DEFAULT '',
    area VARCHAR(255) NOT NULL DEFAULT '',
    meeting_type VARCHAR(100) NOT NULL DEFAULT '',
    participants TEXT NOT NULL,
    duration_minutes SMALLINT UNSIGNED,
    summary TEXT NOT NULL,
    status VARCHAR(100) NOT NULL DEFAULT '',
    follow_up TEXT NOT NULL,
    source_document_url TEXT,
    calendar_event_url TEXT,
    materials_url TEXT,
    PRIMARY KEY (id),
    UNIQUE KEY meetings_source_id (source_id),
    KEY meetings_date (meeting_date, id),
    CONSTRAINT meetings_context_fk FOREIGN KEY (context_id) REFERENCES meeting_contexts (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS participants (
    id BIGINT NOT NULL AUTO_INCREMENT,
    name VARCHAR(255) NOT NULL,
    PRIMARY KEY (id),
    UNIQUE KEY participants_name (name),
    CONSTRAINT participants_name_not_blank CHECK (CHAR_LENGTH(TRIM(name)) > 0)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS meeting_participants (
    meeting_id BIGINT NOT NULL,
    participant_id BIGINT NOT NULL,
    PRIMARY KEY (meeting_id, participant_id),
    CONSTRAINT meeting_participants_meeting_fk FOREIGN KEY (meeting_id) REFERENCES meetings (id) ON DELETE CASCADE,
    CONSTRAINT meeting_participants_person_fk FOREIGN KEY (participant_id) REFERENCES participants (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS context_participants (
    context_id BIGINT NOT NULL,
    participant_id BIGINT NOT NULL,
    PRIMARY KEY (context_id, participant_id),
    CONSTRAINT context_participants_context_fk FOREIGN KEY (context_id) REFERENCES meeting_contexts (id) ON DELETE CASCADE,
    CONSTRAINT context_participants_person_fk FOREIGN KEY (participant_id) REFERENCES participants (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS meeting_notes (
    meeting_id BIGINT NOT NULL,
    document JSON NOT NULL,
    PRIMARY KEY (meeting_id),
    CONSTRAINT meeting_notes_meeting_fk FOREIGN KEY (meeting_id) REFERENCES meetings (id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS meeting_decisions (
    id BIGINT NOT NULL AUTO_INCREMENT,
    source_id VARCHAR(191),
    meeting_id BIGINT NOT NULL,
    decision_date DATE,
    project VARCHAR(255) NOT NULL DEFAULT '',
    description TEXT NOT NULL,
    rationale TEXT,
    status VARCHAR(100),
    reference_url TEXT,
    PRIMARY KEY (id),
    UNIQUE KEY meeting_decisions_source_id (source_id),
    CONSTRAINT decisions_meeting FOREIGN KEY (meeting_id) REFERENCES meetings (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS meeting_open_questions (
    id BIGINT NOT NULL AUTO_INCREMENT,
    source_id VARCHAR(191),
    meeting_id BIGINT NOT NULL,
    project VARCHAR(255) NOT NULL DEFAULT '',
    description TEXT NOT NULL,
    assignee VARCHAR(255),
    status VARCHAR(100),
    resolution TEXT,
    resolved_date DATE,
    PRIMARY KEY (id),
    UNIQUE KEY meeting_questions_source_id (source_id),
    CONSTRAINT questions_meeting FOREIGN KEY (meeting_id) REFERENCES meetings (id)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS meeting_documents (
    id BIGINT NOT NULL AUTO_INCREMENT,
    meeting_id BIGINT,
    source_id VARCHAR(191) NOT NULL,
    kind ENUM('minutes', 'template', 'archive') NOT NULL,
    title VARCHAR(255) NOT NULL,
    body LONGTEXT NOT NULL,
    source_url TEXT NOT NULL,
    PRIMARY KEY (id),
    UNIQUE KEY meeting_documents_source_id (source_id),
    CONSTRAINT documents_meeting FOREIGN KEY (meeting_id) REFERENCES meetings (id)
) ENGINE=InnoDB;
