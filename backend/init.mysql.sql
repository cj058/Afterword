CREATE DATABASE afterword CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE afterword;
CREATE TABLE `Events` (
    `Owner` char(36) NOT NULL,
    `Cursor` bigint NOT NULL,
    `Id` char(36) NOT NULL,
    `Entity` longtext NOT NULL,
    `EntityId` longtext NOT NULL,
    `Stream` varchar(256) NOT NULL,
    `Version` bigint NOT NULL,
    `Json` longtext NOT NULL,
    PRIMARY KEY (`Owner`, `Cursor`)
);


CREATE UNIQUE INDEX `IX_Events_Owner_Id` ON `Events` (`Owner`, `Id`);


CREATE UNIQUE INDEX `IX_Events_Owner_Stream_Version` ON `Events` (`Owner`, `Stream`, `Version`);
