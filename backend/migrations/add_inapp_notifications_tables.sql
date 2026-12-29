-- Backward-compatible, idempotent migration for Trakly In-App Notification Center.
-- Safe to run on Hostinger MariaDB production database without affecting existing tables or records.

CREATE TABLE IF NOT EXISTS `in_app_notifications` (
  `id` INT NOT NULL AUTO_INCREMENT,
  `event_key` VARCHAR(180) NULL,
  `organisation_id` INT NULL,
  `company_id` INT NULL,
  `company_name` VARCHAR(200) NULL,
  `actor_user_id` INT NULL,
  `actor_name` VARCHAR(150) NULL,
  `actor_profile_pic` VARCHAR(500) NULL,
  `notification_type` VARCHAR(40) NOT NULL DEFAULT 'activity',
  `module` VARCHAR(80) NOT NULL,
  `section` VARCHAR(100) NULL,
  `action` VARCHAR(50) NOT NULL DEFAULT 'Updated',
  `entity_type` VARCHAR(80) NULL,
  `entity_id` INT NULL,
  `entity_name` VARCHAR(255) NULL,
  `title` VARCHAR(255) NOT NULL,
  `message` TEXT NOT NULL,
  `changes_summary` TEXT NULL,
  `media_url` VARCHAR(500) NULL,
  `fallback_icon` VARCHAR(60) NULL,
  `target_route` VARCHAR(100) NULL,
  `target_params_json` TEXT NULL,
  `required_permission` VARCHAR(120) NULL,
  `min_scope` VARCHAR(30) NOT NULL DEFAULT 'company',
  `created_at` DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_inapp_notif_event_key` (`event_key`),
  KEY `ix_inapp_notif_org_id` (`organisation_id`),
  KEY `ix_inapp_notif_comp_id` (`company_id`),
  KEY `ix_inapp_notif_actor_user_id` (`actor_user_id`),
  KEY `ix_inapp_notif_type` (`notification_type`),
  KEY `ix_inapp_notif_module` (`module`),
  KEY `ix_inapp_notif_entity_type` (`entity_type`),
  KEY `ix_inapp_notif_created_at` (`created_at`),
  KEY `ix_inapp_notif_comp_created` (`company_id`, `created_at`),
  KEY `ix_inapp_notif_org_created` (`organisation_id`, `created_at`),
  KEY `ix_inapp_notif_type_created` (`notification_type`, `created_at`),
  KEY `ix_inapp_notif_module_created` (`module`, `created_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `in_app_notification_user_states` (
  `id` INT NOT NULL AUTO_INCREMENT,
  `notification_id` INT NOT NULL,
  `user_id` INT NOT NULL,
  `is_read` TINYINT(1) NOT NULL DEFAULT 0,
  `read_at` DATETIME NULL,
  `is_deleted` TINYINT(1) NOT NULL DEFAULT 0,
  `deleted_at` DATETIME NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_inapp_notif_user_state` (`notification_id`, `user_id`),
  KEY `ix_inapp_notif_user_state_notif_id` (`notification_id`),
  KEY `ix_inapp_notif_user_state_user_id` (`user_id`),
  KEY `ix_inapp_notif_user_state_lookup` (`user_id`, `is_deleted`, `is_read`, `notification_id`),
  CONSTRAINT `fk_inapp_notif_user_state_notif`
    FOREIGN KEY (`notification_id`) REFERENCES `in_app_notifications` (`id`)
    ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `in_app_notification_watermarks` (
  `user_id` INT NOT NULL,
  `mark_all_read_before` DATETIME NULL,
  `updated_at` DATETIME NULL,
  PRIMARY KEY (`user_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
