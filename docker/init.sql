CREATE DATABASE IF NOT EXISTS `policial_party_manager` DEFAULT CHARACTER SET utf8mb4 DEFAULT COLLATE utf8mb4_0900_ai_ci;
USE `policial_party_manager`;
-- ==== tb_user ====
create table tb_user
(
    id              int auto_increment comment '用户id'
        primary key,
    username        varchar(10) default 'no_name'               not null comment '用户名',
    password        varchar(64) default (md5(_utf8mb4'123456')) not null comment '密码',
    create_time     timestamp   default CURRENT_TIMESTAMP       not null comment '用户创建时间',
    update_time     timestamp                                   not null on update CURRENT_TIMESTAMP comment '最后一次更新',
    last_login_time timestamp   default CURRENT_TIMESTAMP       not null comment '最近一次登录',
    status          tinyint     default 1                       not null comment '用户状态
1 启用
2 停用',
    constraint tb_user_pk
        unique (username),
    constraint chk_status
        check (`status` in (1, 2))
)
    comment '用户表';

create index tb_user_status_index
    on tb_user (status);

create index tb_user_username_index
    on tb_user (username);

-- ==== tb_role ====
create table tb_role
(
    id          int auto_increment
        primary key,
    role_name   varchar(20) not null comment '角色名称（以 ROLE_ 开头）',
    description varchar(20) null comment '角色描述',
    constraint chk_role_code_prefix
        check (`role_name` like _utf8mb4'ROLE_%')
)
    comment '角色表';

-- ==== tb_activity_type ====
create table tb_activity_type
(
    id            int auto_increment
        primary key,
    name          varchar(10)          not null comment '类型名称',
    need_sign     tinyint(1) default 1 not null comment '是否需要签到',
    count_to_file tinyint(1) default 1 not null comment '是否计入档案'
)
    comment '活动类型';

-- ==== tb_study ====
create table tb_study
(
    id   int auto_increment
        primary key,
    name varchar(30) not null comment '课程名',
    type varchar(20) not null comment '类型（自由文本，如 必修/选修/专题）',
    constraint tb_study_name_uindex
        unique (name)
)
    comment '课程';

create index tb_study_type_index
    on tb_study (type);

-- ==== tb_identity ====
create table tb_identity
(
    id            int auto_increment
        primary key,
    identity_name varchar(20) not null comment '身份名',
    level         int         null comment '发展阶段1-6',
    role_id       int         null comment '对应角色id（仅展示映射，不参与鉴权；身份变更永不联动登录角色）',
    description   text        null comment '说明',
    constraint tb_identity_identity_name_uindex
        unique (identity_name),
    constraint tb_identity_tb_role_id_fk
        foreign key (role_id) references tb_role (id)
)
    comment '政治身份';

-- ==== tb_role_permission ====
create table tb_role_permission
(
    id              int auto_increment
        primary key,
    role_id         int         not null comment '角色id',
    permission_name varchar(20) not null comment '权限名称',
    constraint tb_role_permission_role_id_permission_name_uindex
        unique (role_id, permission_name),
    constraint tb_role_permission_tb_role_id_fk
        foreign key (role_id) references tb_role (id)
            on delete cascade
)
    comment '角色权限关联表';

-- ==== tb_user_role ====
create table tb_user_role
(
    id      int auto_increment
        primary key,
    user_id int not null comment '用户id',
    role_id int null,
    constraint tb_user_role_user_id_role_id_uindex
        unique (user_id, role_id),
    constraint tb_user_role_tb_role_id_fk
        foreign key (role_id) references tb_role (id)
            on delete cascade,
    constraint tb_user_role_tb_user_id_fk
        foreign key (user_id) references tb_user (id)
            on delete cascade
)
    comment '用户角色关联表';

-- ==== tb_branch ====
create table tb_branch
(
    id           int auto_increment
        primary key,
    branch_name  varchar(20)                          not null comment '支部名称',
    college      varchar(10)                          not null comment '所属学院',
    secretary_id int                                  not null comment '支部书记用户id',
    description  text                                 null comment '支部简介',
    create_time  timestamp  default CURRENT_TIMESTAMP not null comment '创建时间',
    update_time  timestamp  default CURRENT_TIMESTAMP not null on update CURRENT_TIMESTAMP comment '修改时间',
    status       tinyint(1) default 1                 not null comment '状态（1：正常，0：已删除）',
    constraint tb_branch_tb_user_id_fk
        foreign key (secretary_id) references tb_user (id)
)
    comment '党支部表';

create index tb_branch_college_index
    on tb_branch (college);

-- ==== tb_user_detail ====
create table tb_user_detail
(
    user_id              int         not null comment '用户id'
        primary key,
    branch_id            int         null comment '所属党支部id',
    student_id           varchar(10) not null comment '学生id',
    phone                varchar(11) null comment '手机号',
    name                 varchar(12) not null comment '学生姓名',
    email                varchar(25) null comment '邮箱',
    identity_card_number varchar(18) null comment '身份证号',
    gender               varchar(10) null comment '性别',
    college              varchar(50) null comment '学院',
    grade                varchar(10) null comment '年级',
    major                varchar(50) null comment '专业',
    class_name           varchar(50) null comment '班级',
    contact_person       varchar(50) null comment '紧急联系人',
    remark               varchar(500) null comment '备注',
    identity_id          int          null comment '当前政治身份（FK tb_identity；NULL=未登记；身份变更审批生效时写回）',
    constraint tb_user_detail_email_uindex
        unique (email),
    constraint tb_user_detail_email_user_id_uindex
        unique (email, user_id),
    constraint tb_user_detail_phone_uindex
        unique (phone),
    constraint tb_user_detail_phone_user_id_uindex
        unique (phone, user_id),
    constraint tb_user_detail_student_id_user_id_uindex
        unique (student_id, user_id),
    constraint tb_user_detail_tb_branch_id_fk
        foreign key (branch_id) references tb_branch (id),
    constraint tb_user_detail_tb_identity_id_fk
        foreign key (identity_id) references tb_identity (id),
    constraint tb_user_detail_tb_user_id_fk
        foreign key (user_id) references tb_user (id)
            on delete cascade
)
    comment '用户详情';

-- ==== tb_activity ====
create table tb_activity
(
    id          int auto_increment
        primary key,
    branch_id   int                                     null comment '支部id（空=校级活动）',
    title       varchar(200) default '无标题'           not null comment '标题',
    description varchar(2000)                           null comment '活动简介',
    type        int                                     null comment '活动类型',
    cover       varchar(500)                            null comment '封面图
file: 开头为本地图片
url: 开头为网络图片',
    start_time  datetime                                null comment '开始时间',
    end_time    datetime                                null comment '结束时间',
    create_time timestamp   default CURRENT_TIMESTAMP not null comment '创建时间',
    update_time timestamp   default CURRENT_TIMESTAMP not null on update CURRENT_TIMESTAMP comment '更改时间',
    constraint tb_activity_tb_activity_type_id_fk
        foreign key (type) references tb_activity_type (id),
    constraint tb_activity_tb_branch_id_fk
        foreign key (branch_id) references tb_branch (id)
            on delete cascade
)
    comment '活动表';

-- ==== tb_activity_detail ====
create table tb_activity_detail
(
    activity_id          int                            not null
        primary key,
    creator_id           int                            not null comment '创建人id',
    location             polygon                        null comment '地点(为null则为线上活动)',
    location_description varchar(500)                   null default null comment '地址(文字说明)',
    sign_start           datetime                       null comment '签到开始时间',
    sign_end             datetime                       null comment '签到结束时间',
    max_participants     int                            null comment '人数上限(为null则为无人数限制)',
    status               tinyint                        not null default 1 comment '活动状态',
    constraint tb_activity_detail_tb_activity_id_fk
        foreign key (activity_id) references tb_activity (id)
            on delete cascade,
    constraint tb_activity_detail_tb_user_id_fk
        foreign key (creator_id) references tb_user (id),
    constraint check_status
        check (`status` in (0, 1, 2))
)
    comment '活动详情';

-- ==== tb_activity_identity ====
create table tb_activity_identity
(
    id              int auto_increment
        primary key,
    activity_id     int         not null comment '活动id',
    target_identity int         not null comment '目标身份',
    grade           int         null comment '年级（NULL=不限年级）',
    college         varchar(10) null comment '学院',
    constraint tb_activity_identity_tb_activity_id_fk
        foreign key (activity_id) references tb_activity (id),
    constraint tb_activity_identity_tb_identity_id_fk
        foreign key (target_identity) references tb_identity (id)
)
    comment '活动目标身份';

-- ==== tb_sign_record ====
create table tb_sign_record
(
    id          int auto_increment
        primary key,
    activity_id int         not null comment '活动id',
    user_id     int         not null comment '用户id',
    sign_time   timestamp   not null comment '签到时间',
    sign_type   varchar(10) null comment '签到类型（sign=本人签到，makeup=补签）',
    device      varchar(10) null comment '签到设备（web/app/mini 等，可空）',
    location    point       null comment '地点（POINT，可空；读写按 WKT 字符串处理）',
    remark      varchar(20) null comment '备注',
    constraint tb_sign_record_activity_user_uindex
        unique (activity_id, user_id),
    constraint tb_sign_record_tb_activity_id_fk
        foreign key (activity_id) references tb_activity (id),
    constraint tb_sign_record_tb_user_id_fk
        foreign key (user_id) references tb_user (id)
)
    comment '签到记录';

-- ==== tb_activity_signup ====
create table tb_activity_signup
(
    id          int auto_increment
        primary key,
    activity_id int         not null comment '活动id',
    user_id     int         not null comment '用户id',
    signup_time timestamp default CURRENT_TIMESTAMP not null comment '报名时间',
    constraint tb_activity_signup_activity_user_uindex
        unique (activity_id, user_id),
    constraint tb_activity_signup_tb_activity_id_fk
        foreign key (activity_id) references tb_activity (id),
    constraint tb_activity_signup_tb_user_id_fk
        foreign key (user_id) references tb_user (id)
)
    comment '活动报名';

-- ==== tb_activity_leave ====
create table tb_activity_leave
(
    id          int auto_increment
        primary key,
    activity_id int                                  not null comment '活动id',
    user_id     int                                  not null comment '请假人id',
    reason      varchar(200)                         null comment '请假理由',
    operator_id int                                  not null comment '录入人id',
    status      tinyint    default 1                 not null comment '状态（1：生效，0：已撤销）',
    create_time timestamp  default CURRENT_TIMESTAMP not null comment '录入时间',
    update_time timestamp  default CURRENT_TIMESTAMP not null on update CURRENT_TIMESTAMP comment '更新时间',
    constraint tb_activity_leave_activity_user_uindex
        unique (activity_id, user_id),
    constraint tb_activity_leave_tb_activity_id_fk
        foreign key (activity_id) references tb_activity (id),
    constraint tb_activity_leave_tb_user_id_fk
        foreign key (user_id) references tb_user (id),
    constraint tb_activity_leave_tb_operator_id_fk
        foreign key (operator_id) references tb_user (id)
)
    comment '活动请假（与签到记录是两个生命周期的实体：已批准的预期 vs 已发生的事实）';

create index tb_activity_leave_activity_id_index
    on tb_activity_leave (activity_id);

create index tb_activity_leave_user_id_index
    on tb_activity_leave (user_id);

-- ==== tb_study_record ====
create table tb_study_record
(
    id          int auto_increment
        primary key,
    user_id     int                                 not null comment '用户id',
    course_id   int                                 not null comment '课程id',
    study_time  time                                not null comment '学时',
    score       decimal(5, 2)                       not null comment '成绩（0~100，两位小数）',
    url         varchar(30)                         null comment '证书链接',
    remark      text                                null comment '备注',
    create_time timestamp default CURRENT_TIMESTAMP not null comment '创建时间',
    constraint tb_study_record_user_id_course_id_uindex
        unique (user_id, course_id),
    constraint tb_study_record_tb_study_id_fk
        foreign key (course_id) references tb_study (id),
    constraint tb_study_record_tb_user_id_fk
        foreign key (user_id) references tb_user (id)
)
    comment '学习记录';

create index tb_study_record_user_id_index
    on tb_study_record (user_id);

-- ==== tb_thought_report ====
create table tb_thought_report
(
    id            int auto_increment
        primary key,
    user_id       int                                   not null comment '用户id',
    reviewer_id   int                                   not null comment '审阅人（提交时自动派定为本人的支部书记）',
    title         varchar(100) default '无标题'         not null comment '标题',
    content       text                                  null comment '内容',
    file          varchar(50)                           null comment '附件地址（file: 前缀相对路径，可空）',
    status        tinyint                               not null comment '审阅状态（1：待审阅，2：通过，3：驳回）',
    review_remark varchar(50)                           null comment '审阅建议',
    submit_time   timestamp   default CURRENT_TIMESTAMP not null comment '提交时间',
    review_time   timestamp                             null comment '审阅时间',
    constraint chk_thought_report_status
        check (`status` in (1, 2, 3)),
    constraint tb_thought_report_tb_user_id_fk
        foreign key (user_id) references tb_user (id),
    constraint tb_thought_report_tb_user_id_fk_2
        foreign key (reviewer_id) references tb_user (id)
)
    comment '思想汇报表';

create index tb_thought_report_reviewer_id_index
    on tb_thought_report (reviewer_id);

create index tb_thought_report_user_id_index
    on tb_thought_report (user_id);

-- ==== tb_news ====
create table tb_news
(
    id          int auto_increment
        primary key,
    author      int               not null comment '作者',
    title       varchar(10)       not null comment '标题',
    cover       varchar(100)      null comment '封面',
    type        varchar(10)       null comment '类型',
    status      tinyint default 1 not null comment '状态',
    content     longtext          not null comment '正文',
    view_count  int     default 1 not null comment '浏览量',
    create_time timestamp         null comment '创建时间',
    update_time timestamp         null comment '修改时间',
    constraint tb_news_tb_user_id_fk
        foreign key (author) references tb_user (id),
    constraint checker
        check (`status` in (1, 2))
)
    comment '新闻';

create index tb_news_author_index
    on tb_news (author);

-- ==== tb_notice ====
create table tb_notice
(
    id           int auto_increment
        primary key,
    title        varchar(30) default '无标题'          not null comment '标题',
    content      text                                  not null comment '内容(以file:开头时识别为文件)',
    status       tinyint     default 1                 not null comment '状态
1 : 正常
2 : 已经删除
3 : 延期展示',
    publisher_id int         default 0                 not null comment '发布者的id ( 0为系统发布 )',
    publish_time timestamp   default (now())           not null,
    update_time  timestamp   default CURRENT_TIMESTAMP not null on update CURRENT_TIMESTAMP comment '修改时间',
    start_time   timestamp                             null comment '开始时间',
    end_time     timestamp                             null comment '结束时间',
    constraint tb_notice_tb_user_id_fk
        foreign key (publisher_id) references tb_user (id)
            on delete set default,
    constraint status_check
        check (`status` in (1, 2, 3))
)
    comment '公告表';

create index tb_notice_title_index
    on tb_notice (title);

-- ==== tb_notice_top ====
create table tb_notice_top
(
    id        int auto_increment
        primary key,
    notice_id int           not null comment '公告id',
    role_id   int default 0 not null comment '给哪些用户置顶(0为所有用户)',
    constraint tb_notice_top_tb_notice_id_fk
        foreign key (notice_id) references tb_notice (id)
            on update cascade on delete cascade,
    constraint tb_notice_top_tb_role_id_fk
        foreign key (role_id) references tb_role (id)
            on update set default on delete set default
)
    comment '公告置顶消息';

-- ==== tb_identity_change ====
create table tb_identity_change
(
    id            int auto_increment
        primary key,
    user_id       int                                  not null comment '用户id',
    from_identity int                                  null comment '从什么身份（首次登记可为 NULL）',
    to_identity   int                                  not null comment '到什么身份',
    operator_id   int                                  not null comment '发起操作者id',
    reason        text                                 null comment '变更原因',
    status        tinyint    default 1                 not null comment '单据状态（0：作废，1：待审批，2：已生效，3：驳回）',
    reviewer_id   int                                  null comment '审批人（仅 super_admin 审批）',
    review_time   timestamp                            null comment '审批时间',
    review_remark varchar(50)                          null comment '审批意见',
    create_time   timestamp  default CURRENT_TIMESTAMP not null comment '发起时间',
    constraint chk_identity_change_status
        check (`status` in (0, 1, 2, 3)),
    constraint tb_identity_change_tb_identity_id_fk
        foreign key (from_identity) references tb_identity (id),
    constraint tb_identity_change_tb_identity_id_fk_2
        foreign key (to_identity) references tb_identity (id),
    constraint tb_identity_change_tb_user_id_fk
        foreign key (user_id) references tb_user (id),
    constraint tb_identity_change_tb_user_id_fk_2
        foreign key (reviewer_id) references tb_user (id)
)
    comment '政治身份变更单（两阶段：支管/超管发起 -> 超管审批；生效才写回 tb_user_detail.identity_id）';

create index tb_identity_change_operator_id_index
    on tb_identity_change (operator_id);

create index tb_identity_change_user_id_index
    on tb_identity_change (user_id);

create index tb_identity_change_status_index
    on tb_identity_change (status);

-- ==== tb_user_mentor ====
create table tb_user_mentor
(
    id          int auto_increment
        primary key,
    user_id     int                                  not null comment '被培养人id（tb_user.id）',
    mentor_id   int                                  not null comment '培养联系人id（tb_user.id，须为党员）',
    status      tinyint    default 1                 not null comment '状态（1：在职，0：已移除）',
    create_time timestamp  default CURRENT_TIMESTAMP not null comment '创建时间',
    update_time timestamp  default CURRENT_TIMESTAMP not null on update CURRENT_TIMESTAMP comment '更新时间',
    constraint tb_user_mentor_user_mentor_uindex
        unique (user_id, mentor_id),
    constraint tb_user_mentor_tb_user_id_fk
        foreign key (user_id) references tb_user (id),
    constraint tb_user_mentor_tb_mentor_id_fk
        foreign key (mentor_id) references tb_user (id)
)
    comment '培养联系人（与 tb_user_detail.contact_person 紧急联系人无关）';

create index tb_user_mentor_user_id_index
    on tb_user_mentor (user_id);

create index tb_user_mentor_mentor_id_index
    on tb_user_mentor (mentor_id);

-- ==== tb_cultivation_material ====
create table tb_cultivation_material
(
    id            int auto_increment
        primary key,
    user_id       int                                  not null comment '成员id（tb_user.id）',
    material_type varchar(20)                          not null comment '材料类型（入党申请书/思想汇报/政审材料/培训证书/其他）',
    file          varchar(255)                         not null comment '文件地址（file: 前缀相对路径）',
    file_name     varchar(100)                         null comment '原始文件名',
    uploader_id   int                                  not null comment '上传人id（tb_user.id）',
    remark        varchar(200)                         null comment '备注',
    status        tinyint    default 1                 not null comment '状态（1：正常，0：已删除）',
    create_time   timestamp  default CURRENT_TIMESTAMP not null comment '创建时间',
    constraint tb_cultivation_material_tb_user_id_fk
        foreign key (user_id) references tb_user (id),
    constraint tb_cultivation_material_tb_uploader_id_fk
        foreign key (uploader_id) references tb_user (id)
)
    comment '培养材料（电子培养档案的素材）';

create index tb_cultivation_material_user_id_index
    on tb_cultivation_material (user_id);

-- 系统角色种子（databases.sql 遗漏，缺失会导致启动抛「所选角色不存在」）
INSERT INTO tb_role (id, role_name, description) VALUES
 (1,'ROLE_SUPER_ADMIN','超级管理员'),(2,'ROLE_BRANCH_ADMIN','支部管理员'),(3,'ROLE_STUDENT','普通成员');
-- 政治身份字典
INSERT INTO tb_identity (identity_name, level, role_id, description) VALUES
 ('普通学生',1,NULL,'非党员'),('入党申请人',2,NULL,'已提交申请'),('积极分子',3,NULL,'已确定为积极分子'),
 ('发展对象',4,NULL,'已确定为发展对象'),('预备党员',5,NULL,'已批准预备'),('正式党员',6,NULL,'已转正');
