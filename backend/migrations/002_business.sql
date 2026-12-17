USE afterword;
CREATE TABLE `Accounts` (
    `Id` char(36) NOT NULL,
    `Name` varchar(48) NOT NULL,
    `Hash` longtext NOT NULL,
    `Stamp` char(36) NOT NULL,
    PRIMARY KEY (`Id`)
);


CREATE TABLE `Plans` (
    `Owner` char(36) NOT NULL,
    `Id` varchar(120) COLLATE utf8mb4_0900_bin NOT NULL,
    `Title` longtext NOT NULL,
    `Kind` longtext NOT NULL,
    `Book` longtext NOT NULL,
    `Exercise` longtext NOT NULL,
    `Target` int NOT NULL,
    `Time` longtext NULL,
    `Start` date NOT NULL,
    `RepeatDays` longtext NOT NULL,
    PRIMARY KEY (`Owner`, `Id`),
    CONSTRAINT `FK_Plans_Accounts_Owner` FOREIGN KEY (`Owner`) REFERENCES `Accounts` (`Id`) ON DELETE RESTRICT
);


CREATE TABLE `Progress` (
    `Owner` char(36) NOT NULL,
    `Id` varchar(120) COLLATE utf8mb4_0900_bin NOT NULL,
    `PositionMs` int NOT NULL,
    `FurthestMs` int NOT NULL,
    `Version` bigint NOT NULL,
    PRIMARY KEY (`Owner`, `Id`),
    CONSTRAINT `FK_Progress_Accounts_Owner` FOREIGN KEY (`Owner`) REFERENCES `Accounts` (`Id`) ON DELETE RESTRICT
);


CREATE TABLE `Words` (
    `Owner` char(36) NOT NULL,
    `Id` varchar(120) COLLATE utf8mb4_0900_bin NOT NULL,
    `Meaning` longtext NOT NULL,
    `SentenceId` longtext NOT NULL,
    `DueUtc` datetime(6) NOT NULL,
    `IntervalDays` int NOT NULL,
    `Version` bigint NOT NULL,
    PRIMARY KEY (`Owner`, `Id`),
    CONSTRAINT `FK_Words_Accounts_Owner` FOREIGN KEY (`Owner`) REFERENCES `Accounts` (`Id`) ON DELETE RESTRICT
);


CREATE TABLE `Occurrences` (
    `Owner` char(36) NOT NULL,
    `Id` varchar(120) COLLATE utf8mb4_0900_bin NOT NULL,
    `PlanId` varchar(120) COLLATE utf8mb4_0900_bin NOT NULL,
    `Title` longtext NOT NULL,
    `Target` int NOT NULL,
    `Week` date NOT NULL,
    `Date` date NULL,
    `Status` longtext NOT NULL,
    `Version` bigint NOT NULL,
    PRIMARY KEY (`Owner`, `Id`),
    CONSTRAINT `FK_Occurrences_Accounts_Owner` FOREIGN KEY (`Owner`) REFERENCES `Accounts` (`Id`) ON DELETE RESTRICT,
    CONSTRAINT `FK_Occurrences_Plans_Owner_PlanId` FOREIGN KEY (`Owner`, `PlanId`) REFERENCES `Plans` (`Owner`, `Id`) ON DELETE RESTRICT
);


CREATE TABLE `Reviews` (
    `Owner` char(36) NOT NULL,
    `Id` varchar(120) COLLATE utf8mb4_0900_bin NOT NULL,
    `WordId` varchar(120) COLLATE utf8mb4_0900_bin NOT NULL,
    `Rating` int NOT NULL,
    `ReviewedUtc` datetime(6) NOT NULL,
    `NextDueUtc` datetime(6) NOT NULL,
    `Scheduler` longtext NOT NULL,
    PRIMARY KEY (`Owner`, `Id`),
    CONSTRAINT `FK_Reviews_Accounts_Owner` FOREIGN KEY (`Owner`) REFERENCES `Accounts` (`Id`) ON DELETE RESTRICT,
    CONSTRAINT `FK_Reviews_Words_Owner_WordId` FOREIGN KEY (`Owner`, `WordId`) REFERENCES `Words` (`Owner`, `Id`) ON DELETE RESTRICT
);


CREATE TABLE `Activities` (
    `Owner` char(36) NOT NULL,
    `Id` varchar(120) COLLATE utf8mb4_0900_bin NOT NULL,
    `OccurrenceId` varchar(120) COLLATE utf8mb4_0900_bin NULL,
    `Kind` longtext NOT NULL,
    `Title` longtext NOT NULL,
    `OccurredUtc` datetime(6) NOT NULL,
    `Minutes` int NOT NULL,
    `StartPage` int NULL,
    `EndPage` int NULL,
    `Distance` double NULL,
    `Note` longtext NOT NULL,
    `Version` bigint NOT NULL,
    PRIMARY KEY (`Owner`, `Id`),
    CONSTRAINT `FK_Activities_Accounts_Owner` FOREIGN KEY (`Owner`) REFERENCES `Accounts` (`Id`) ON DELETE RESTRICT,
    CONSTRAINT `FK_Activities_Occurrences_Owner_OccurrenceId` FOREIGN KEY (`Owner`, `OccurrenceId`) REFERENCES `Occurrences` (`Owner`, `Id`) ON DELETE RESTRICT
);


CREATE UNIQUE INDEX `IX_Accounts_Name` ON `Accounts` (`Name`);


CREATE INDEX `IX_Activities_Owner_OccurredUtc` ON `Activities` (`Owner`, `OccurredUtc`);


CREATE INDEX `IX_Activities_Owner_OccurrenceId` ON `Activities` (`Owner`, `OccurrenceId`);


CREATE INDEX `IX_Occurrences_Owner_PlanId` ON `Occurrences` (`Owner`, `PlanId`);


CREATE INDEX `IX_Occurrences_Owner_Week` ON `Occurrences` (`Owner`, `Week`);


CREATE INDEX `IX_Reviews_Owner_ReviewedUtc` ON `Reviews` (`Owner`, `ReviewedUtc`);


CREATE INDEX `IX_Reviews_Owner_WordId` ON `Reviews` (`Owner`, `WordId`);


CREATE INDEX `IX_Words_Owner_DueUtc` ON `Words` (`Owner`, `DueUtc`);


