USE [AAD] 
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO







ALTER PROCEDURE [dbo].[usp_ww_labor_metric_productivity_by_day_header]
	@in_ww_username		NVARCHAR(MAX),
	@in_wh_id			NVARCHAR(10),
	@in_employee_id		NVARCHAR(10),
	@in_metric_area		NVARCHAR(10),
	@in_metric_type		NVARCHAR(30),
	@in_work_shift		NVARCHAR(30),
	@in_pick_type		NVARCHAR(10), --4.0
	@in_work_date		DATETIME,
	@in_year			NVARCHAR(4)
	--@in_group_voice_consol INT
AS

/****************************************************************************************************************************************************************************************
	Description: Webwise page header for productivity report by day - page 73

	Version		Date		Initials	Repo		Notes
	-------		--------	--------	-----		----------------------------------------------------------------------
	1.0			20180319	STS						      Created
	2.0			20201216	BEW-HWF					    Removed group voice for consolidations
	3.0			20240626	BEW-HWF					    Corrected calc for different pick types and changed row_number order by to goal_rate
	4.0			20261203	NYK-HWF		HW12.26		Readded pick_type to the filters
	4.1			20261205	NYK-HWF		HW12.26		Fixed pick_type filter and adjust error message

**********************************************************************************Sample Call*************************************************************************

	EXECUTE [usp_ww_labor_metric_productivity_by_day_header] 
			'BEW', 'LDC', 'ALL', 'CAS', 'REPLENISHMENT', 'DAY', '2/24/2021', '20210' 
*****************************************************************************************************************************************************************************************/


BEGIN
SET NOCOUNT ON; -- Always use NOCOUNT for All procedures

DECLARE @error_num INT,
		@error_msg NVARCHAR(MAX)

BEGIN TRY--Put procedure in Try/Catch so deadlocks can be caught
	--Clear Deadlock Flag and other variables

		
SELECT
			d.wh_id,
			'GROUP TOTAL' AS [name] , 
			CASE WHEN d.metric_area LIKE '%_CONSOL' THEN REPLACE(d.metric_area, '_CONSOL', '') ELSE d.metric_area END as metric_area,
			d.metric_type,
			d.work_shift,
			CASE WHEN d.pick_type = 'TOTE' THEN REPLACE(d.pick_type, 'TOTE', 'LTC') ELSE d.pick_type END AS pick_type,  
			CONVERT(NVARCHAR(20), d.date, 107) as [date],
			d.day_of_week,
			SUM(d.units_processed) as piece_total,
			SUM(d.lps_processed) as lp_total,
			ROUND(CAST(SUM(d.hours_worked) AS DECIMAL(10,5)),5)  as hours_total,
			CAST(SUM(d.units_processed) / CASE WHEN SUM(d.hours_worked) = 0 THEN 1 ELSE SUM(d.hours_worked) END AS DECIMAL(10,2)) as pieces_per_hour,
			CAST(SUM(d.lps_processed) / CASE WHEN SUM(d.hours_worked) = 0 THEN 1 ELSE SUM(d.hours_worked) END AS DECIMAL(10,2)) as lps_per_hour,
			0 as goal_rate,
			CONVERT(NVARCHAR(10), 'NA')  as level_identifier
		INTO #temp_header 
		FROM t_labor_metric_detail d WITH (NOLOCK)
		INNER JOIN  t_labor_metric_type lmt WITH (NOLOCK)
			ON d.metric_type = lmt.metric_type
			AND d.wh_id = lmt.wh_id
		WHERE d.wh_id = @in_wh_id
			AND (@in_employee_id = 'ALL' OR d.employee_id = @in_employee_id)
			AND (@in_metric_area = 'ALL' OR CASE WHEN d.metric_area LIKE '%_CONSOL'  THEN REPLACE(d.metric_area, '_CONSOL', '') ELSE d.metric_area END = @in_metric_area)
			AND (@in_metric_type = 'ALL' OR d.metric_type = @in_metric_type)
			AND (@in_work_shift = 'ALL' OR d.work_shift = @in_work_shift)
			--AND (@in_pick_type = '%' OR d.pick_type = @in_pick_type) --BEW 20201214 --4.0
			AND d.[date] = @in_work_date 
		GROUP BY
			d.wh_id,
			CASE WHEN d.metric_area LIKE '%_CONSOL' THEN REPLACE(d.metric_area, '_CONSOL', '') ELSE d.metric_area END,
			d.metric_type,
			CASE WHEN d.pick_type = 'TOTE' THEN REPLACE(d.pick_type, 'TOTE', 'LTC') ELSE d.pick_type END, --bew 
			d.[date],
			d.work_shift,
			d.day_of_week
			--d.period_id -- BEW 20201214
		HAVING  CAST(SUM(d.hours_worked) AS DECIMAL(10,2)) > 0 --eliminate records with 0 hours
		--update pick types 
		UPDATE t
		SET   pick_type = ISNULL(l.pick_type, 'ALL') 
		FROM #temp_header t 
		LEFT JOIN t_labor_incentive_levels l WITH (NOLOCK)
			ON t.wh_id = l.wh_id 
			AND t.metric_area = l.metric_area
			AND t.metric_type = l.metric_type
			AND t.day_of_week = l.day_of_week
			AND t.work_shift = l.work_shift
			AND t.pick_type = l.pick_type 
		--sum the above output if multiple records 
		--will have two outputs if configured with LTC and CAS pick type for metric_type 
		SELECT   h.wh_id
				,h.[name]
				,h.metric_area
				,h.metric_type
				,h.work_shift
				,h.pick_type
				,h.[date]
				,h.day_of_week
				,SUM(piece_total) AS piece_total 
				,SUM(lp_total) AS lp_total
				,cast(sum(hours_total) AS decimal(10,4)) as hours_total
				,CAST(SUM(piece_total) /  SUM(hours_total) AS DECIMAL(10,2)) as pieces_per_hour
				,CAST(SUM(lp_total) /  SUM(hours_total) AS DECIMAL(10,2)) as lps_per_hour
				--,sum(lp_total) / SUM(hours_total) as lps_per_hour 
				,h.goal_rate
				,h.level_identifier
				,CASE WHEN calculation_metric = 'LP' THEN 1
					WHEN calculation_metric = 'PIECE' THEN 2
				ELSE calculation_metric 
				END AS calculation_metric 
			INTO #temp_header2 
		FROM #temp_header h 
		INNER JOIN  t_labor_metric_type lmt WITH (NOLOCK)
			ON h.metric_type = lmt.metric_type
			AND h.wh_id = lmt.wh_id
		WHERE @in_pick_type = '%' OR pick_type = @in_pick_type --4.1
		GROUP BY 
				 h.wh_id
				,h.[name]
				,h.metric_area
				,h.metric_type
				,h.work_shift
				,h.pick_type
				,h.[date]
				,h.day_of_week
				,h.goal_rate
				,h.level_identifier
				,lmt.calculation_metric

		UPDATE t
		SET goal_rate = s.goal_rate,
			level_identifier = s.level_identifier
			--payout_rate = s.payout,
			--payout = ROUND(s.payout * piece_total,2)
		FROM #temp_header2 t
		INNER JOIN t_labor_metric_type lmt WITH (NOLOCK)
			ON t.metric_type = lmt.metric_type
			AND t.wh_id = lmt.wh_id
		INNER JOIN
		(
			SELECT
				ROW_NUMBER() OVER (PARTITION BY il.wh_id, il.metric_area, il.work_shift, il.metric_type, il.day_of_week, il.pick_type, t2.name ORDER BY il.goal_rate DESC) as row_num, --(3.0) 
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
			FROM #temp_header2 t2
			LEFT JOIN t_labor_incentive_levels il WITH (NOLOCK)
				ON t2.wh_id = il.wh_id
				AND t2.metric_area = il.metric_area
				AND t2.work_shift = il.work_shift
				AND t2.metric_type = il.metric_type
				AND t2.day_of_week = il.day_of_week
				AND t2.pick_type = il.pick_type --(3.0) 
				AND t2.[name] = 'GROUP TOTAL'
			WHERE t2.pieces_per_hour >= il.goal_rate
		) s
			ON t.wh_id = s.wh_id
			AND t.metric_area = s.metric_area
			AND t.work_shift = s.work_shift
			AND t.metric_type = s.metric_type
			AND t.day_of_week = s.day_of_week
			AND t.pick_type = s.pick_type --(3.0) 
			--AND t.employee_id = s.employee_id
		WHERE s.row_num = 1
			AND lmt.calculation_metric = 'PIECE'
			AND t.[name] = 'GROUP TOTAL'

		--update for lp payouts
		UPDATE t
		SET goal_rate = s.goal_rate,
			level_identifier = s.level_identifier,
			--payout_rate = s.payout,
			--payout = ROUND(s.payout * lp_total,2), 
			pick_type = s.pick_type
		FROM #temp_header2 t
		INNER JOIN t_labor_metric_type lmt WITH (NOLOCK)
			ON t.metric_type = lmt.metric_type
			AND t.wh_id = lmt.wh_id
		INNER JOIN
		(
			SELECT
				ROW_NUMBER() OVER (PARTITION BY il.wh_id, il.metric_area, il.work_shift, il.metric_type, il.pick_type, il.day_of_week, t2.name ORDER BY il.goal_rate DESC) as row_num, --(3.0) 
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
			FROM #temp_header2 t2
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
		
		 --'<span style="color:BLACK;background-color:WHITE;font-size:400%">' + 'GROUP TOTAL: '  +  '</span>' + '</b>', 
		 --+ '<span style = "font-size:400%">' +  + '</span>'  + '</b>' ,
		 	+ CONCAT('<span Style = "font-size:300%">',  CASE WHEN calculation_metric = 1 THEN  'Team LPs/Hr: '  
															WHEN calculation_metric = 2 THEN 'Team Pieces/Hr: '
														else NULL END , '</span>' )
			+ CONCAT('<span Style = "color:WHITE;background-color:BLACK;font-size:400%">',  CASE WHEN calculation_metric = 1 THEN  lps_per_hour  
															WHEN calculation_metric = 2 THEN pieces_per_hour 
														else NULL END , '</span>' ),
			+ '&nbsp', + '&nbsp', + '&nbsp',  + '&nbsp',
			--+ '<br>', 
			+ CONCAT('<span Style = "font-size:300%">',  'Team Level: '
														 , '</span>' ), 
			--+ CONCAT( '<span Style = "color:WHITE;background-color:BLUE;font-size:400%">',  level_identifier ,
			--											  '</span>'  ),
			CASE when level_identifier = 'MIN' THEN 
					+ CONCAT( '<span Style = "color:WHITE;background-color:BLACK;font-size:400%">' ,level_identifier , 
										'</span>')
				when level_identifier = 'LVL1' THEN 
					+ CONCAT( '<span Style = "color:WHITE;background-color:#0065a4;font-size:400%">' ,level_identifier , 
										'</span>')
				when level_identifier = 'LVL2' THEN 
					+ CONCAT( '<span Style = "color:WHITE;background-color:#64C750;font-size:400%">' ,level_identifier , 
										'</span>')
				when level_identifier = 'NA' THEN 
					+ CONCAT( '<span Style = "color:WHITE;background-color:SALMON;font-size:400%">' ,level_identifier , 
										'</span>')
			END 
								--GREEN = 2, BLUE = 1, BLACK STANDARD, RED = BEL							 														 
	FROM #temp_header2  h
	WHERE  @in_metric_area = h.metric_area
		AND @in_wh_id = h.wh_id
		AND @in_metric_type = h.metric_type
			
	
END TRY
BEGIN CATCH
  
	SELECT 
		@error_num = ERROR_NUMBER(),
		@error_msg = CONVERT(NVARCHAR, ERROR_NUMBER())+' '+ERROR_MESSAGE()

	IF @@TRANCOUNT > 0
	BEGIN
		ROLLBACK TRAN
	END

	SELECT @error_msg = LEFT('SQL Error ' + CONVERT(VARCHAR(12), @error_num) , 20)

	--4.1
	IF @error_num = 245
	BEGIN
		SET @error_msg = 'NO HEADER FOR FILTER SELECTION'
	END
	--4.1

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
