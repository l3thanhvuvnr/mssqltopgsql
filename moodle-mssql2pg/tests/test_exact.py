from moodle_mssql2pg.discover import Discovered
from moodle_mssql2pg.exact import (
    recopy_table,
    run_exact,
    source_select,
    update_statement,
)


class FakeSource:
    def __init__(self, rows):
        self.rows = rows
        self.sql = []

    def stream(self, sql, size=20_000):
        self.sql.append(sql)
        yield self.rows


class FakeTarget:
    def __init__(self, columns):
        self.columns = columns
        self.executed = []
        self.copied = []

    def fetch_values(self, sql):
        return [f"{c}\t{t}" for c, t in self.columns.items()]

    def execute(self, sql):
        self.executed.append(sql)

    def execute_count(self, sql):
        self.executed.append(sql)
        return 2

    def copy_rows(self, sql, buf):
        self.copied.append(buf.read())


def test_source_select_reads_values_as_exact_strings():
    sql = source_select("dbo", "mdl_grade_grades", ["finalgrade", "rawgrade"])
    assert sql == (
        "SELECT [id], CONVERT(VARCHAR(80), [finalgrade], 2), "
        "CONVERT(VARCHAR(80), [rawgrade], 2) FROM [dbo].[mdl_grade_grades]"
    )


def test_update_statement_only_touches_rows_that_differ():
    sql = update_statement(
        "public", "mdl_quiz", ["grade"], {"grade": "numeric"}, "_exact_mdl_quiz"
    )
    assert sql == (
        'UPDATE "public"."mdl_quiz" t SET "grade" = s."grade"::numeric '
        'FROM "_exact_mdl_quiz" s WHERE t.id = s.id '
        'AND (t."grade" IS DISTINCT FROM s."grade"::numeric);'
    )


def test_recopy_table_copies_nulls_and_drops_temp_table():
    src = FakeSource([(1, "1234.56789"), (2, None)])
    dst = FakeTarget({"id": "bigint", "finalgrade": "numeric"})
    result = recopy_table(src, dst, "dbo", "public", "mdl_grade_grades", ["finalgrade"])
    assert (result.rows_read, result.rows_fixed, result.skipped) == (2, 2, None)
    assert dst.copied == ["1,1234.56789\n2,\\N\n"]
    assert dst.executed[-1] == 'DROP TABLE IF EXISTS "_exact_mdl_grade_grades";'


def test_recopy_table_without_id_is_reported_not_guessed():
    dst = FakeTarget({"code": "text", "amount": "numeric"})
    result = recopy_table(FakeSource([]), dst, "dbo", "public", "khdt", ["amount"])
    assert result.skipped == "khong co cot id"
    assert dst.executed == []


def test_run_exact_visits_each_table():
    disc = Discovered([], [], [], {}, {}, exact_columns={"mdl_a": ["x"], "mdl_b": ["y"]})
    dst = FakeTarget({"id": "bigint", "x": "numeric", "y": "smallint"})
    results = run_exact(FakeSource([(1, "5")]), dst, "dbo", "public", disc)
    assert [r.table for r in results] == ["mdl_a", "mdl_b"]
