USE [AAD] 
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO





ALTER PROCEDURE [dbo].[usp_ww_labor_metric_productivity_by_day]
	@in_ww_username		NVARCHAR(MAX),
	@in_wh_id			NVARCHAR(10),
	@in_employee_id		NVARCHAR(10),
	@in_metric_area		NVARCHAR(10),
	@in_metric_type		NVARCHAR(30),
	@in_work_shift		NVARCHAR(30),
	@in_pick_type		NVARCHAR(10), --bew --4.0
	@in_work_date		DATETIME,
	@in_year			NVARCHAR(4)
	--@in_group_voice_consol INT
AS

/****************************************************************************************************************************************************************************************
 Description: Labor Metrics report page # 73 

 Version	Date		Initials	Repo		Notes
 -------	--------	--------	-----		---------------------------------------------------------------------------------------------------------------
 1.0		20180319	STS						Created
 2.0		20201216	BEW-HWF					Removed filter fields. Added new fields to output. Always include consolidations
 3.0		20240620	BEW-HWF					Fixed calculation for GROUP TOTAL row for piece count calculations. 
 4.0		20261203	NYK-HWF		HW12.26		Readded pick_type to the filters
 4.1		20261205	NYK-HWF		HW12.26		Fixed pick_type filter	

*****************************************************************************Sample Call*************************************************************************************************
EXECUTE [usp_ww_labor_metric_productivity_by_day]
		'BEW', 'LDC', '%', '%', '%', '%', '2019-09-16 00:00:00.000', '2019'
*****************************************************************************************************************************************************************************************/


BEGIN
SET NOCOUNT ON; -- Always use NOCOUNT for All procedures

DECLARE @error_num INT,
		@error_msg NVARCHAR(MAX)

BEGIN TRY--Put procedure in Try/Catch so deadlocks can be caught
	--Clear Deadlock Flag and other variables

--(3.0) Begin
	IF OBJECT_ID('tempdb..#temp_prod') IS NOT NULL 
	BEGIN
		DROP TABLE #temp_prod
	END
	IF OBJECT_ID('tempdb..#temp_prod2') IS NOT NULL 
	BEGIN
		DROP TABLE #temp_prod2
	END

--(3.0) End 
	
		CREATE TABLE #temp_prod
		(
			unique_id INT IDENTITY(1,1),
			wh_id NVARCHAR(10),
			employee_id NVARCHAR(10),
			employee_name NVARCHAR(30),
			metric_area NVARCHAR(10),
			metric_type NVARCHAR(30),
			work_shift NVARCHAR(30),
			pick_type NVARCHAR(10), --BEW 
			[date] NVARCHAR(30),
			day_of_week NVARCHAR(30),
			piece_total INT,
			line_total INT, --05122021
			lp_total INT,
			shorts_total INT,
			hours_total DECIMAL(10,5),
			pieces_per_hour DECIMAL(10,2),
			lps_per_hour DECIMAL(10,2),
			lines_per_hour DECIMAL(10,2), --05122021
			goal_rate FLOAT,
			level_identifier NVARCHAR(30),
			payout_rate FLOAT,
			payout FLOAT,
			period_id INT --BEW 20201214
		)

		INSERT INTO #temp_prod
		SELECT
			d.wh_id,
			d.employee_id,
			e.[name],
			--CASE WHEN @in_group_voice_consol = 1 THEN REPLACE(d.metric_area, '_CONSOL', '') ELSE d.metric_area END as metric_area,
			CASE WHEN d.metric_area LIKE '%_CONSOL' THEN REPLACE(d.metric_area, '_CONSOL', '') ELSE d.metric_area END as metric_area,
			d.metric_type,
			d.work_shift,
			--MAX(ISNULL(il.pick_type, 'ALL' )) as pick_type, --bew
			CASE WHEN d.pick_type = 'TOTE' THEN REPLACE(d.pick_type, 'TOTE', 'LTC') ELSE d.pick_type END AS pick_type,  
			CONVERT(NVARCHAR(20), d.date, 107) as [date],
			d.day_of_week,
			SUM(d.units_processed) as piece_total,
			SUM(d.lines_processed) as line_total, 
			SUM(d.lps_processed) as lp_total,
			SUM(d.shorts) as shorts_total,
			ROUND(CAST(SUM(d.hours_worked) AS DECIMAL(10,5)),5)  as hours_total,
			CAST(SUM(d.units_processed) / CASE WHEN SUM(d.hours_worked) = 0 THEN 1 ELSE SUM(d.hours_worked) END AS DECIMAL(10,2)) as pieces_per_hour,
			CAST(SUM(d.lps_processed) / CASE WHEN SUM(d.hours_worked) = 0 THEN 1 ELSE SUM(d.hours_worked) END AS DECIMAL(10,2)) as lps_per_hour,
			CAST(SUM(d.lines_processed) / CASE WHEN SUM(d.hours_worked) = 0 THEN 1 ELSE SUM(d.hours_worked) END AS DECIMAL(10,2)) as lps_per_hour, --05122021
			0 as goal_rate,
			CONVERT(NVARCHAR(10), 'NA')  as level_identifier,
			0 as payout_rate,
			0 as payout,
			d.period_id --BEW 20201214
		FROM t_labor_metric_detail d WITH (NOLOCK)
		INNER JOIN t_employee e WITH (NOLOCK)
			ON d.employee_id = e.id
		WHERE d.wh_id = @in_wh_id
		AND (@in_employee_id = 'ALL' OR d.employee_id = @in_employee_id)
		AND (@in_metric_area = 'ALL' OR CASE WHEN d.metric_area LIKE '%_CONSOL'  THEN REPLACE(d.metric_area, '_CONSOL', '') ELSE d.metric_area END = @in_metric_area)
		AND (@in_metric_type = 'ALL' OR d.metric_type = @in_metric_type)
		AND (@in_work_shift = 'ALL' OR d.work_shift = @in_work_shift)
		--AND (@in_pick_type = '%' OR d.pick_type IN (@in_pick_type, @pick_type)) --BEW 20201214 --4.0
		AND d.date = @in_work_date 
		GROUP BY
			d.employee_id,
			e.name,
			d.wh_id,
			--CASE WHEN @in_group_voice_consol = 1 THEN REPLACE(d.metric_area, '_CONSOL', '') ELSE d.metric_area END,
			CASE WHEN d.metric_area LIKE '%_CONSOL' THEN REPLACE(d.metric_area, '_CONSOL', '') ELSE d.metric_area END,
			d.metric_type,
			d.pick_type, --bew 
			d.date,
			d.work_shift,
			d.day_of_week,
			d.period_id -- BEW 20201214
		HAVING  CAST(SUM(d.hours_worked) AS DECIMAL(10,2)) > 0 --eliminate records with 0 hours

		--update pick type to match incentive levels set
		UPDATE t
		SET   pick_type = ISNULL(l.pick_type, 'ALL') 
		FROM #temp_prod t 
		LEFT JOIN t_labor_incentive_levels l WITH (NOLOCK)
			ON t.wh_id = l.wh_id 
			AND t.metric_area = l.metric_area
			AND t.metric_type = l.metric_type
			AND t.day_of_week = l.day_of_week
			AND t.work_shift = l.work_shift
			AND t.pick_type = l.pick_type 

		--create new table with updated pick types
		CREATE TABLE #temp_prod2
		(
			unique_id INT IDENTITY(1,1),
			wh_id NVARCHAR(10),
			employee_id NVARCHAR(10),
			[name] NVARCHAR(30),
			metric_area NVARCHAR(10),
			metric_type NVARCHAR(30),
			work_shift NVARCHAR(30),
			pick_type NVARCHAR(10), --BEW 
			date NVARCHAR(30),
			day_of_week NVARCHAR(30),
			piece_total INT,
			line_total INT, ----05122021
			lp_total INT,
			shorts_total INT,
			hours_total DECIMAL(10,5),
			pieces_per_hour DECIMAL(10,2),
			lps_per_hour DECIMAL(10,2),
			lines_per_hour DECIMAL(10,2), 
			goal_rate FLOAT,
			level_identifier NVARCHAR(30),
			payout_rate FLOAT,
			payout FLOAT,
			period_id INT --BEW 20201214
		)

		INSERT INTO #temp_prod2
		SELECT 
			wh_id,
			employee_id,
			employee_name,
			metric_area,
			metric_type,
			work_shift,
			pick_type,
			[date],
			day_of_week,
			sum(piece_total) as piece_total,
			sum(line_total) as line_total, --05122021
			sum(lp_total) as lp_total,
			sum(shorts_total) as shorts_total,
			cast(sum(hours_total) AS decimal(10,4)) as hours_total,
			CAST(SUM(piece_total) /  SUM(hours_total) AS DECIMAL(10,2)) as pieces_per_hour,
			CAST(SUM(lp_total) /  SUM(hours_total) AS DECIMAL(10,2)) as lps_per_hour,
			CAST(SUM(line_total) /  SUM(hours_total) AS DECIMAL(10,2)) as lines_per_hour,
			goal_rate,
			level_identifier,
			payout_rate,
			payout,
			period_id 
		FROM #temp_prod 
		WHERE @in_pick_type = '%' OR pick_type = @in_pick_type --4.1
		GROUP BY  
				wh_id,
				employee_id,
				employee_name,
				metric_area,
				metric_type,
				work_shift,
				pick_type,
				[date],
				day_of_week,
				goal_rate,
				level_identifier,
				payout_rate,
				payout,
				period_id


		--group totals 
		INSERT INTO #temp_prod2
		SELECT   
				wh_id,
				NULL, --emp id
				'GROUP TOTAL' as [name], --emp_name
				metric_area, --metric_area
				metric_type, --metric_type
				work_shift, --work_shift
				pick_type, --pick_type 
				[date],
				day_of_week,
				SUM(piece_total) as piece_total,
				SUM(line_total) as line_total, --05122021
				SUM(lp_total) as lp_total,
				SUM(shorts_total) as shorts_total,
				SUM(hours_total) AS hours_total,
				CAST(SUM(piece_total) / CASE WHEN SUM(hours_total) = 0 THEN 1 ELSE SUM(hours_total) END AS DECIMAL(10,2)) as pieces_per_hour, --pieces_per_hour,
				CAST(SUM(lp_total) / CASE WHEN SUM(hours_total) = 0 THEN 1 ELSE SUM(hours_total) END AS DECIMAL(10,2)) as lps_per_hour, --lps_per_hour,
				CAST(SUM(line_total) / CASE WHEN SUM(hours_total) = 0 THEN 1 ELSE SUM(hours_total) END AS DECIMAL(10,2)) as lines_per_hour,
				NULL, --goal_rate, 
				NULL, --level_identifier,
				NULL,
				NULL,
				period_id 
		FROM #temp_prod2
		WHERE @in_pick_type = '%' OR pick_type = @in_pick_type --4.1
		group by 
				wh_id,
				--name,
				metric_area,
				metric_type,
				work_shift,
				pick_type,
				[date],
				day_of_week, 
				--pieces_per_hour,
				--lps_per_hour,
				--goal_rate,
				--level_identifier,
				period_id

		--update for piece payouts
		UPDATE t
		SET goal_rate = s.goal_rate,
			level_identifier = s.level_identifier,
			payout_rate = s.payout,
			payout = ROUND(s.payout * piece_total,2) --BEW
		FROM #temp_prod2 t
		INNER JOIN t_labor_metric_type lmt WITH (NOLOCK)
			ON t.metric_type = lmt.metric_type
			AND t.wh_id = lmt.wh_id
		INNER JOIN
		(
			SELECT
				ROW_NUMBER() OVER (PARTITION BY il.wh_id, il.metric_area, il.work_shift, il.metric_type, il.day_of_week, il.pick_type, t2.employee_id ORDER BY il.goal_rate DESC) as row_num, --(3.0) Changed ORDER BY from il.payout
				t2.wh_id,
				t2.metric_area,
				t2.work_shift,
				t2.metric_type,
				t2.day_of_week, 
				il.pick_type,   
				t2.date,
				t2.employee_id,
				il.goal_rate,
				il.level_identifier,
				il.payout
			FROM #temp_prod2 t2
			LEFT JOIN t_labor_incentive_levels il WITH (NOLOCK)
				ON t2.wh_id = il.wh_id
				AND t2.metric_area = il.metric_area
				AND t2.work_shift = il.work_shift
				AND t2.metric_type = il.metric_type
				AND t2.day_of_week = il.day_of_week
				AND t2.pick_type = il.pick_type --(3.0) Added to Join 
			WHERE t2.pieces_per_hour >= il.goal_rate
		) s
			ON t.wh_id = s.wh_id
			AND t.metric_area = s.metric_area
			AND t.work_shift = s.work_shift
			AND t.metric_type = s.metric_type
			AND t.day_of_week = s.day_of_week
			AND t.pick_type = s.pick_type --(3.0) Added to Join
			AND t.employee_id = s.employee_id
		WHERE s.row_num = 1
			AND lmt.calculation_metric = 'PIECE'

		--update for lp payouts
		UPDATE t
		SET goal_rate = s.goal_rate,
			level_identifier = s.level_identifier,
			payout_rate = s.payout,
			payout = ROUND(s.payout * lp_total, 2),
			pick_type = s.pick_type
		FROM #temp_prod2 t
		INNER JOIN t_labor_metric_type lmt WITH (NOLOCK)
			ON t.metric_type = lmt.metric_type
			AND t.wh_id = lmt.wh_id
		INNER JOIN
		(
			SELECT
				ROW_NUMBER() OVER (PARTITION BY il.wh_id, il.metric_area, il.work_shift, il.metric_type, il.pick_type, il.day_of_week, t2.employee_id ORDER BY il.goal_rate DESC) as row_num, --(3.0) Changed ORDER BY from il.payout
				t2.wh_id,
				t2.metric_area,
				t2.work_shift,
				t2.metric_type,
				t2.day_of_week,
				il.pick_type,
				t2.date,
				t2.employee_id,
				il.goal_rate,
				il.level_identifier,
				il.payout
			FROM #temp_prod2 t2
			LEFT JOIN t_labor_incentive_levels il WITH (NOLOCK)
				ON t2.wh_id = il.wh_id
				AND t2.metric_area = il.metric_area
				AND t2.work_shift = il.work_shift
				AND t2.metric_type = il.metric_type
				AND t2.day_of_week = il.day_of_week
				--AND t2.pick_type = il.pick_type
			WHERE t2.lps_per_hour >= il.goal_rate
		) s
			ON t.wh_id = s.wh_id
			AND t.metric_area = s.metric_area
			AND t.work_shift = s.work_shift
			AND t.metric_type = s.metric_type
			AND t.day_of_week = s.day_of_week
			--AND t.pick_type = s.pick_type
			AND t.employee_id = s.employee_id 
		WHERE s.row_num = 1
			AND lmt.calculation_metric = 'LP'
		
		--update group totals 
			--update for piece payouts
		UPDATE t
		SET goal_rate = s.goal_rate,
			level_identifier = s.level_identifier,
			payout_rate = s.payout,
			payout = ROUND(s.payout * piece_total,2)
		FROM #temp_prod2 t
		INNER JOIN t_labor_metric_type lmt WITH (NOLOCK)
			ON t.metric_type = lmt.metric_type
			AND t.wh_id = lmt.wh_id
		INNER JOIN
		(
			SELECT
				ROW_NUMBER() OVER (PARTITION BY il.wh_id, il.metric_area, il.work_shift, il.metric_type, il.day_of_week, il.pick_type, t2.name ORDER BY il.goal_rate DESC) as row_num, --(3.0) Changed ORDER BY from il.payout
				t2.wh_id,
				t2.metric_area,
				t2.work_shift,
				t2.metric_type,
				t2.day_of_week, 
				il.pick_type,   
				t2.[date],
				t2.[name],
				il.goal_rate,
				il.level_identifier,
				il.payout
			FROM #temp_prod2 t2
			LEFT JOIN t_labor_incentive_levels il WITH (NOLOCK)
				ON t2.wh_id = il.wh_id
				AND t2.metric_area = il.metric_area
				AND t2.work_shift = il.work_shift
				AND t2.metric_type = il.metric_type
				AND t2.day_of_week = il.day_of_week
				AND t2.pick_type = il.pick_type --(3.0) Added to Join
				AND t2.[name] = 'GROUP TOTAL'
			WHERE t2.pieces_per_hour >= il.goal_rate
		) s
			ON t.wh_id = s.wh_id
			AND t.metric_area = s.metric_area
			AND t.work_shift = s.work_shift
			AND t.metric_type = s.metric_type
			AND t.day_of_week = s.day_of_week
			AND t.pick_type = s.pick_type --(3.0) Added to Join 
			--AND t.employee_id = s.employee_id
		WHERE s.row_num = 1
			AND lmt.calculation_metric = 'PIECE'
			AND t.[name] = 'GROUP TOTAL'

		--update for lp payouts
		UPDATE t
		SET goal_rate = s.goal_rate,
			level_identifier = s.level_identifier,
			payout_rate = s.payout,
			payout = ROUND(s.payout * lp_total,2), 
			pick_type = s.pick_type
		FROM #temp_prod2 t
		INNER JOIN t_labor_metric_type lmt WITH (NOLOCK)
			ON t.metric_type = lmt.metric_type
			AND t.wh_id = lmt.wh_id
		INNER JOIN
		(
			SELECT
				ROW_NUMBER() OVER (PARTITION BY il.wh_id, il.metric_area, il.work_shift, il.metric_type, il.pick_type, il.day_of_week, t2.name ORDER BY il.goal_rate DESC) as row_num, --(3.0) Changed ORDER BY from il.payout
				t2.wh_id,
				t2.metric_area,
				t2.work_shift,
				t2.metric_type,
				t2.day_of_week,
				il.pick_type,
				t2.[date],
				t2.[name],
				il.goal_rate,
				il.level_identifier,
				il.payout
			FROM #temp_prod2 t2
			LEFT JOIN t_labor_incentive_levels il WITH (NOLOCK)
				ON t2.wh_id = il.wh_id
				AND t2.metric_area = il.metric_area
				AND t2.work_shift = il.work_shift
				AND t2.metric_type = il.metric_type
				AND t2.day_of_week = il.day_of_week
				--AND t2.pick_type = il.pick_type
				AND t2.[name] = 'GROUP TOTAL' 
			WHERE t2.lps_per_hour >= il.goal_rate
		) s
			ON t.wh_id = s.wh_id
			AND t.metric_area = s.metric_area
			AND t.work_shift = s.work_shift
			AND t.metric_type = s.metric_type
			AND t.day_of_week = s.day_of_week
			--AND t.pick_type = s.pick_type
			--AND t.name = 'GROUP TOTAL'  
		WHERE s.row_num = 1
			AND lmt.calculation_metric = 'LP'
			AND t.[name] = 'GROUP TOTAL'
		

		
		SELECT 
			CASE WHEN level_identifier = 'LVL2' THEN '{{BGCOLOR=#64C750}}' --level 1 is blue 
				WHEN level_identifier = 'NA' THEN   '{{BGCOLOR=SALMON}}'
				WHEN level_identifier = 'LVL1' THEN '{{BGCOLOR=#009ddc}}' --008dc6
					END as color,--BEW 20201214 
			wh_id,
			employee_id,
			UPPER([name]) as employee_name, 
			metric_area,
			metric_type,
			work_shift,
			pick_type,
			[date],
			day_of_week,
			piece_total,
			line_total, --05122021
			lp_total,
			shorts_total,
			hours_total,
			pieces_per_hour,
			lps_per_hour, 
			lines_per_hour, 
			goal_rate, 
			level_identifier,
			payout_rate,
			CONCAT('$',payout) AS payout,
			period_id
		FROM #temp_prod2
		ORDER BY
			CASE WHEN name = 'GROUP TOTAL' THEN 1 ELSE 0 end DESC , --BEW 20210122
			lps_per_hour DESC,
			pieces_per_hour DESC,
			employee_id
	
	

END TRY
BEGIN CATCH
  
	SELECT 
		@error_num = ERROR_NUMBER(),
		@error_msg = CONVERT(NVARCHAR, ERROR_NUMBER())+' '+ERROR_MESSAGE()

	IF @@TRANCOUNT > 0
	BEGIN
		ROLLBACK TRAN
	END

	SELECT @error_msg = LEFT('SQL Error ' + @error_msg + ', line=' + CONVERT(VARCHAR(12), ERROR_LINE()) , 20)
	RAISERROR(@error_msg, 0, 1)


	BEGIN
		RAISERROR(@error_msg,18,1)
		RETURN
	END
END CATCH

EXITLABEL:
	
	RETURN

END

GO
