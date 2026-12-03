USE [AAD] 
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO



ALTER PROCEDURE [dbo].[usp_lpp_move_to_dest]  
			@in_employee_id   NVARCHAR(10),  
			@in_device_id   NVARCHAR(60),  
			@in_wh_id    NVARCHAR(10),  
			@in_fork_id    NVARCHAR(50),  
			@in_menu_process  NVARCHAR(130),  
			@in_tran_type   NVARCHAR(3),  
			@out_sysshort   NVARCHAR(20) OUTPUT,  
			@out_deadlock_flag  INT    OUTPUT,  
			@in_hu_id    NVARCHAR(22),  
			@in_item_number   NVARCHAR(30),  
			@in_lot_number   NVARCHAR(30),  
			@in_variant_code  NVARCHAR(30),  
			@in_location_id   NVARCHAR(50),  
			@in_uom     NVARCHAR(10),  
			@in_qty     INT,  
			@in_partial_flag  INT,  
			@in_dest_hu_id   NVARCHAR(22),  
			@in_all_lpns_flag  INT,  
			@in_all_items_flag  INT,  
			@in_all_lots_flag  INT,  
			@in_all_variants_flag INT,  
			@in_dialog_field  NVARCHAR(MAX),  
			@in_flag_not_sugg_loc   INT,  
			@out_fork_lpn_count  INT    OUTPUT,  
			@out_multi_item_flag INT    OUTPUT,  
			@out_multi_lot_flag  INT    OUTPUT,  
			@out_multi_variant_flag INT    OUTPUT,  
			@out_hu_type   NVARCHAR(10) OUTPUT,  
			@out_item_number  NVARCHAR(30) OUTPUT,  
			@out_item_desc   NVARCHAR(60) OUTPUT,  
			@out_lot_number   NVARCHAR(30) OUTPUT,  
			@out_lot_display  NVARCHAR(20) OUTPUT,  
			@out_variant_code  NVARCHAR(30) OUTPUT,  
			@out_variant_display NVARCHAR(20) OUTPUT,  
			@out_hu_id    NVARCHAR(22) OUTPUT,  
			@out_default_uom  NVARCHAR(10) OUTPUT,  
			@out_conversion_factor FLOAT   OUTPUT
			,@in_debug INT = 0
AS  
  
/****************************************************************************************************************************************************************************************  
1.0
STS 20170421  
 Moves to destination for putaway  
KNC 2/8/18 Added logic to create exception log when fill of a pickface is over it's max  
TTU 9/17/2018 Using [usf_get_home_location] w/ updated search logic for home location  
TTU 3/6/2019 If putaway is to a pick slot location, will use Replenishment transaction type  
STS 5/29/2020 Update to create inventory adjustment for negative inventory
TTU 4/28/2021 If droping to a non stock location then don't update transaction type (remains 165)
****************************************************************************************************************************************************************************************  
Version	Date		Intials		Repo		Notes
-------	--------	-------		-------		-----------------------------------------------------
2.0		20121203	NYK-HWF		HW12.26 	If user moves lp/item to hold location, then the corresponding sto/hum record will be put on hold
*****************************************************************************************************************************************************************************************/  
  
BEGIN  
SET NOCOUNT ON; -- Always use NOCOUNT for All procedures  
  
DECLARE @error_num   NVARCHAR(MAX),  
	@error_msg   NVARCHAR(MAX),  
	@working_qty INT,  
	@out_start_datetime DATETIME,  
	@out_elapsed  INT,  
	@out_end_datetime DATETIME,  
	@errorcode   INT,  
	@message   NVARCHAR(250),  
	@item_hu_indic  NCHAR(1),  
	@last_loc   NVARCHAR(50),  
	@last_loc_type  NCHAR(1),  
	@loc_type   NCHAR(1),  
	--JVDV 20171004  
	@metric NVARCHAR(50),  
	@metric_area  nvarchar(10),  
	@max_qty INT,  
	@fpk_current_qty INT,  
	@qty_moved  INT,
	@loc_subtype NVARCHAR(20) --TTU 20210428  
  
DECLARE @sto TABLE  
(  
	unique_id INT IDENTITY(1,1),  
	wh_id NVARCHAR(10),  
	location_id NVARCHAR(50),  
	item_number NVARCHAR(30),  
	lot_number NVARCHAR(30),  
	variant_code NVARCHAR(30),  
	type BIGINT,  
	status NCHAR(1),  
	fifo_date DATETIME,  
	expiration_date DATETIME,  
	actual_qty INT,  
	qty_to_move INT,  
	hu_id NVARCHAR(22),  
	uom NVARCHAR(10)  
)  

DECLARE @deleted_sto TABLE
(
	item_number NVARCHAR(30), 
	actual_qty INT,
	wh_id NVARCHAR(10),
	location_id NVARCHAR(50),
	lot_number NVARCHAR(15),
	variant_code NVARCHAR(30)
)  

BEGIN TRY--Put procedure in Try/Catch so deadlocks can be caught  
 --Clear Deadlock Flag and other variables  
	SELECT  
		@out_deadlock_flag = 0,  
		@out_sysshort = NULL,  
		@out_fork_lpn_count = 0,  
		@out_multi_item_flag = 0,  
		@out_multi_lot_flag = 0,  
		@out_multi_variant_flag = 0  
  
	--Get last location replenished to  
	SELECT @last_loc = last_loc_id  
	FROM t_device WITH (NOLOCK)  
	WHERE device_id = @in_device_id  
  
	SELECT @last_loc_type = loc.type  
	FROM t_location loc WITH (NOLOCK)  
	WHERE location_id = @last_loc  
	AND wh_id = @in_wh_id  
  
	--Create temporary table to hold inventory moving  
	INSERT INTO @sto  
	SELECT  
		wh_id,  
		location_id,  
		item_number,  
		lot_number,  
		variant_code,  
		[type],  
		'A', --STS 20180608 - Update to available on putaway  
		fifo_date,  
		expiration_date,  
		actual_qty,  
		CASE @in_partial_flag WHEN 0 THEN actual_qty ELSE 0 END,  
		hu_id,  
		@in_uom  
	FROM t_stored_item WITH (NOLOCK)  
	WHERE location_id = @in_fork_id  
		AND wh_id = @in_wh_id  
		AND (hu_id = ISNULL(@in_hu_id, '') OR @in_all_lpns_flag = 1)  
		AND (item_number = @in_item_number OR @in_all_items_flag = 1)  
		AND (ISNULL(lot_number, '') = ISNULL(@in_lot_number, '') OR @in_all_lots_flag = 1)  
		AND (ISNULL(variant_code, '') = ISNULL(@in_variant_code, '') OR @in_all_variants_flag = 1)  
  
	SELECT  
	@item_hu_indic = item_hu_indicator,  
	@loc_type = [type],
	@loc_subtype = sub_type --TTU 20210428
	FROM t_location WITH (NOLOCK)  
	WHERE location_id = @in_location_id  
		AND wh_id = @in_wh_id  
  
	--KNC 2/8/18 if item controlled location (pick face) check if qty put overfills location from Max  
	IF ISNULL(@item_hu_indic, 'H') = 'I'  
	BEGIN  
		--SELECT TOP 1   
		-- @max_qty = fpk.maximum_replenishment_qty * uom.conversion_factor  
		--FROM t_fwd_pick fpk WITH (NOLOCK)  
		--INNER JOIN t_item_uom uom WITH (NOLOCK)  
		-- ON uom.item_number = fpk.item_number  
		-- AND uom.uom = fpk.uom  
		-- AND uom.wh_id = fpk.wh_id  
		--WHERE fpk.location_id = @in_location_id  
		--  AND fpk.wh_id = @in_wh_id  
		--  AND fpk.item_number = @in_item_number  
  
		--ttu 20180919  
		SELECT TOP 1  
		@max_qty = f.maximum_replenishment_qty * f.conversion_factor  
		FROM usf_get_home_location(@in_wh_id, @in_item_number, @in_variant_code, NULL) f  
		WHERE f.location_id = @in_location_id  
  
		SELECT @qty_moved = @in_qty-- * conversion_factor  
		FROM t_item_uom WITH (NOLOCK)  
		WHERE item_number = @in_item_number  
			AND wh_id = @in_wh_id  
			AND uom = @in_uom  
  
		SELECT @fpk_current_qty = SUM(actual_qty)  
		FROM t_stored_item WITH (NOLOCK)  
		WHERE item_number = @in_item_number  
			AND wh_id = @in_wh_id  
			AND location_id = @in_location_id  
			AND [type] = 0  
	END  
  
	IF @in_partial_flag = 1  
	BEGIN  
		--Apply picked quantity to STO  
		SELECT  
		@working_qty = @in_qty-- * conversion_factor --knc 2/19/18 Qty is already in converted qty don't need to multiply again  
		FROM t_item_uom WITH (NOLOCK)  
		WHERE item_number = @in_item_number  
			AND wh_id = @in_wh_id  
			AND uom = @in_uom  
   
		--AMO - Added to make sure the qty we're trying to move actually exists in sto  
		IF @working_qty > (SELECT SUM(actual_qty) FROM @sto)  
		BEGIN  
			SET @out_sysshort = 'INSUFFICIENT QTY'  
  
			--Need to be able to still send back fork qty --KNC 2/19/18  
			SELECT @out_fork_lpn_count = COUNT(DISTINCT hu_id)  
			FROM t_stored_item WITH (NOLOCK)  
			WHERE location_id = @in_fork_id  
				AND wh_id = @in_wh_id  
  
			GOTO EXITLABEL  
		END  
  
		--Loop until we have applied all the quantity picked to STO  
		WHILE @working_qty > 0  
		BEGIN  
			UPDATE TOP(1) s   
			SET qty_to_move = CASE WHEN actual_qty-qty_to_move > @working_qty  
				THEN @working_qty + qty_to_move   
				ELSE actual_qty - qty_to_move END  
			FROM @sto s   
			WHERE actual_qty > qty_to_move  
				AND CASE WHEN @working_qty = @in_qty   
				THEN 1 ELSE unique_id END = unique_id --Want to make sure identity 1 gets used first since tran elapsed time is applied here.  
  
			SET @working_qty = @in_qty - (SELECT SUM(qty_to_move) from @sto)  
		END  
	END  
	
	--STS 20180321 - If not doing a partial, update the UOM on all sto  
	--records for labor tracking purposes  
	ELSE  
	BEGIN  
		UPDATE s  
		SET uom = ISNULL(iu.uom, 'EA')  
		FROM @sto s  
		INNER JOIN t_item_master itm WITH (NOLOCK)  
			ON itm.item_number = s.item_number  
			AND itm.wh_id = s.wh_id  
		LEFT OUTER JOIN t_item_uom iu WITH (NOLOCK)  
			ON itm.item_number = iu.item_number  
			AND itm.wh_id = iu.wh_id  
			AND itm.purchase_uom = iu.uom  
	END  
  
	BEGIN TRAN  
  
	--Apply the quantities we determined in loop to actual sto table  
	UPDATE sto  
	SET actual_qty = sto.actual_qty - tsto.qty_to_move  
	FROM t_stored_item sto  
	INNER JOIN @sto tsto  
		ON sto.item_number = tsto.item_number  
		AND sto.wh_id = tsto.wh_id  
		AND sto.location_id = tsto.location_id  
		AND sto.[type] = tsto.[type]  
		AND ISNULL(sto.hu_id,'') = ISNULL(tsto.hu_id,'')  
		AND ISNULL(sto.lot_number,'') = ISNULL(tsto.lot_number,'')  
		AND ISNULL(sto.variant_code,'') = ISNULL(tsto.variant_code,'')  
    
	--Delete STO that no longer has any quantity  
	DELETE sto  
	FROM t_stored_item sto  
	INNER JOIN @sto tsto  
		ON sto.item_number = tsto.item_number  
		AND sto.wh_id = tsto.wh_id  
		AND sto.location_id = tsto.location_id  
		AND sto.[type] = tsto.[type]  
		AND ISNULL(sto.hu_id,'') = ISNULL(tsto.hu_id,'')  
		AND ISNULL(sto.lot_number,'') = ISNULL(tsto.lot_number,'')  
		AND ISNULL(sto.variant_code,'') = ISNULL(tsto.variant_code,'')  
	WHERE sto.actual_qty = 0  
  
	IF ISNULL(@in_dest_hu_id, '') <> '' AND @item_hu_indic = 'H'  
	BEGIN  
		--Create HU if does not yet exist  
		INSERT INTO t_hu_master   
			(hu_id  
			,[type]  
			,location_id  
			,fifo_date  
			,wh_id)  
		SELECT   
			@in_dest_hu_id,  
			'IV',  
			@in_location_id,  
			GETDATE(),  
			@in_wh_id      
		WHERE NOT EXISTS ( SELECT 1  
			FROM t_hu_master WITH (NOLOCK)  
			WHERE hu_id = @in_dest_hu_id  
			AND wh_id = @in_wh_id )  
	END  
     
	--Move sto to dest location  
	--Use merge statement in case product already on fork  
	MERGE t_stored_item AS dst   
	USING (SELECT wh_id,  
		@in_location_id as location_id,  
		item_number,  
		lot_number,  
		variant_code,  
		[type],  
		MIN([status]) as [status],  
		MIN(fifo_date) as fifo_date,  
		MIN(expiration_date) as expiration_date,  
		SUM(qty_to_move) as actual_qty,  
		CASE @item_hu_indic 
		WHEN 'H' 
		THEN CASE @in_partial_flag WHEN 0 THEN hu_id ELSE @in_dest_hu_id END  
		END as hu_id  
	FROM @sto
	WHERE qty_to_move > 0  
	--STS 20211028 - Add group by to sum quantity
	GROUP BY
		wh_id,
		item_number,
		lot_number,
		variant_code,
		[type],
		CASE @item_hu_indic  
		WHEN 'H'   
		THEN CASE @in_partial_flag WHEN 0 THEN hu_id ELSE @in_dest_hu_id END  
		END
	) AS src ON src.item_number = dst.item_number   
		AND src.wh_id = dst.wh_id   
		AND src.location_id = dst.location_id   
		AND ISNULL(src.lot_number,'') = ISNULL(dst.lot_number,'')   
		AND ISNULL(src.variant_code,'') = ISNULL(dst.variant_code,'')   
		AND src.[type] = dst.[type]  
		AND ISNULL(src.hu_id, '') = ISNULL(dst.hu_id, '')  
	WHEN MATCHED THEN UPDATE SET
		--BEW 20200504 - If qty in dst loc less than 0, update as if qty was 0. Else use current qty 
		dst.actual_qty = CASE WHEN dst.actual_qty < 0 THEN 0 + src.actual_qty ELSE dst.actual_qty +  src.actual_qty END 
		--dst.actual_qty = dst.actual_qty + src.actual_qty  
	WHEN NOT MATCHED THEN INSERT  
	(	wh_id  
		,item_number  
		,location_id  
		,lot_number  
		,variant_code  
		,[status]  
		,fifo_date  
		,expiration_date  
		,actual_qty  
		,[type]  
		,hu_id)  
	VALUES   
	(	src.wh_id,  
		src.item_number,  
		src.location_id,  
		src.lot_number,  
		src.variant_code,  
		src.[status],  
		src.fifo_date,  
		src.expiration_date,  
		src.actual_qty,  
		src.[type],  
		src.hu_id)
	OUTPUT
		DELETED.item_number, 
		DELETED.actual_qty,
		DELETED.wh_id,
		DELETED.location_id,
		DELETED.lot_number,
		DELETED.variant_code
	INTO @deleted_sto;  
  
	UPDATE hum  
	SET location_id = @in_location_id,  
		[type] = CASE WHEN hum.[type] = 'RP' AND @loc_type <> 'S' THEN 'IV' ELSE hum.[type] END  
	FROM t_hu_master hum  
	INNER JOIN @sto s  
		ON hum.hu_id = s.hu_id  
		AND hum.wh_id = s.wh_id  
	WHERE @in_partial_flag = 0  
		AND @item_hu_indic = 'H'  

	--2.0 BEGIN
	IF @in_debug > 0
	BEGIN
		select 'before'
	END

	IF EXISTS(  SELECT 1
				FROM t_location WITH(NOLOCK)
				WHERE location_id = @in_location_id
					AND wh_id = @in_wh_id
					AND sub_type = 'HOLD') 
	BEGIN
		UPDATE sto 
		SET sto.[status] = 'H'
		FROM t_stored_item sto
		WHERE sto.hu_id = @in_hu_id
				AND sto.location_id = @in_location_id
				AND sto.item_number = @in_item_number
				AND ISNULL(sto.lot_number, '') = ISNULL(@in_lot_number, '')
				AND ISNULL(sto.variant_code, '') = ISNULL(@in_variant_code, '')
				AND sto.wh_id = @in_wh_id

		IF @in_debug > 0
		BEGIN
			select [status], *
			FROM t_stored_item 
			WHERE hu_id = @in_hu_id
				AND location_id = @in_location_id
				AND item_number = @in_item_number
				AND lot_number = ISNULL(@in_lot_number, '')
				AND wh_id = @in_wh_id
		END

		UPDATE hum
		SET hum.[status] = 'H'
		FROM t_hu_master hum
		WHERE hum.hu_id = @in_hu_id
			AND hum.wh_id = @in_wh_id
			
		IF @in_debug > 0
		BEGIN
			select [status], *
			FROM t_hu_master 
			WHERE hu_id = @in_hu_id
				AND wh_id = @in_wh_id
		END
	END
	
	IF @in_debug > 0
	BEGIN
		select 'after'
	END
	--2.0 END

	--Delete HUM if moved to item controlled location and now empty  
	DELETE hum  
	FROM t_hu_master hum  
	INNER JOIN @sto s  
		ON hum.hu_id = s.hu_id  
		AND hum.wh_id = s.wh_id  
	WHERE NOT EXISTS  
	(	SELECT 1  
		FROM t_stored_item sto WITH (NOLOCK)  
		WHERE sto.hu_id = hum.hu_id  
		AND sto.wh_id = hum.wh_id )  
  
	UPDATE loc  
	SET [status] = CASE WHEN sto.sto_id IS NULL THEN 'E' ELSE 'P' END  
	FROM t_location loc  
	LEFT OUTER JOIN t_stored_item sto WITH (NOLOCK)  
		ON loc.location_id = sto.location_id  
		AND loc.wh_id = sto.wh_id  
	WHERE loc.location_id IN (@in_fork_id, @in_location_id)  
		AND loc.wh_id = @in_wh_id  
  
	COMMIT TRAN  
  
	/* Get TRX date/times */  
	EXECUTE usp_trn_calculate_times  
		@in_device_id,  
		@in_employee_id,  
		@in_wh_id,  
		@out_sysshort  OUTPUT,  
		@out_deadlock_flag OUTPUT,  
		@out_start_datetime OUTPUT,  
		@out_elapsed  OUTPUT,  
		@out_end_datetime OUTPUT  
  
	IF ISNULL(@out_sysshort,'') <> '' OR @out_deadlock_flag = 1  
	BEGIN  
		GOTO EXITLABEL  
	END   
  
	--TTU 20190306; Create new transaction for a putaway to pick slot location  
	IF NOT EXISTS(  
	SELECT 1  
	FROM t_transaction trx WITH (NOLOCK)  
	WHERE tran_type = '328'  
	)  
	BEGIN  
		INSERT INTO t_transaction  
		(  
			system_id,  
			tran_type,  
			[description],  
			send_to_adv_link,  
			inventory_action,  
			metric,  
			metric_primary_flag  
		)  
		VALUES  
		(  
			'WA',  
			'328',  
			'(Replen) Putaway to Pick Slot Location',  
			'NO',  
			'NONE',  
			'REPLENISHMENT',  
			1  
		)  
	END  
  
	--TTU 20190306; Use Replen transaction type if putaway to pick slot location  
	SELECT @in_tran_type =   
	CASE WHEN (ISNULL(@loc_type, '') = 'P' AND ISNULL(@loc_subtype,'') = 'NONSTOCK') THEN '165' --TTU 20210428 - Added this case statement
	WHEN ISNULL(@loc_type,'') = 'P'THEN '328'  
	WHEN ISNULL(@last_loc_type, '') = 'M' THEN '167'  
	ELSE '165'  
	END  
   
	--JVDV 20171004 get metric for labor lite functionality  
	SELECT   
		@metric = metric  
	FROM t_transaction WITH (NOLOCK)  
	WHERE tran_type = @in_tran_type   
		AND system_id = 'WA'  
   
  
	--JVDV 20180228 update metric_area selection  
	DECLARE  --JVDV 20180228  
	@replen_area_overstock  NVARCHAR(10)  
  
	SELECT TOP 1  
	@replen_area_overstock = replen_area  
	FROM t_location WITH (NOLOCK)  
	WHERE location_id = @in_location_id  
		AND wh_id = @in_wh_id  
  
	SELECT @metric_area = metric_area  
	FROM t_replen_area WITH (NOLOCK)  
	WHERE replen_area = @replen_area_overstock  
		AND wh_id = @in_wh_id  
  
	--STS 20180321 - If going to a staging location, won't have a metric area, set as STG  
	IF ISNULL(@metric_area, '') = '' AND @loc_type = 'S'  
	BEGIN  
		SET @metric_area = 'STG'  
	END  
  
  
	INSERT INTO t_tran_log_holding  
	(	
		tran_type,  
		[description],  
		start_tran_date,  
		start_tran_time,  
		end_tran_date,  
		end_tran_time,  
		employee_id,  
		wh_id,  
		location_id,  
		location_id_2,  
		item_number,  
		lot_number,  
		variant_code,  
		hu_id,  
		hu_id_2,  
		uom,  
		tran_qty,  
		begin_qty,  
		end_qty,  
		elapsed_time,  
		sys_device,  
		calling_procedure,  
		menu_process,  
		--JVDV 20171004  
		metric,  
		metric_area   
	)  
	SELECT  
		@in_tran_type,  
		CASE @in_tran_type  
		WHEN '328' THEN '(Replen) Putaway to Pick Slot Location' --TTU 20190306  
		WHEN '167' THEN 'LPN Integrate (Put)'  
		WHEN '165' THEN 'LPN Putaway (Put)'  
		ELSE 'Unknown'  
		END, --description  
		CASE WHEN t.unique_id = 1  
		THEN CONVERT(VARCHAR, @out_start_datetime, 101)  
		ELSE CONVERT(VARCHAR, @out_end_datetime, 101)  
		END,  --start_tran_date,  
		CASE WHEN t.unique_id = 1   
		THEN CONVERT(VARCHAR, @out_start_datetime, 108)  
		ELSE CONVERT(VARCHAR, @out_end_datetime, 108)  
		END,  --start_tran_time,  
		CONVERT(DATETIME,CONVERT(VARCHAR(10), @out_end_datetime,101)), --end_tran_date  
		CONVERT(DATETIME,CONVERT(VARCHAR(8), @out_end_datetime,108)), --end_tran_time  
		@in_employee_id,  
		@in_wh_id,  
		@in_fork_id, --location_id  
		@in_location_id, --location_id_2  
		item_number, --item_number  
		lot_number, --lot_number  
		variant_code, --variant_code  
		hu_id,  
		CASE @in_partial_flag WHEN 0 THEN hu_id ELSE @in_dest_hu_id END,  
		uom, --uom,  
		qty_to_move, --tran_qty,  
		qty_to_move, --begin_qty  
		0, --end_qty  
		CASE WHEN t.unique_id = 1 THEN @out_elapsed ELSE 0 END, --elapsed_time  
		@in_device_id,  
		OBJECT_NAME(@@PROCID),  
		@in_menu_process,  
		--JVDV 20171004  
		@metric,  
		@metric_area  
	FROM @sto t  
	WHERE t.qty_to_move > 0  
	ORDER BY unique_id  
  
	SELECT  
		@out_fork_lpn_count = COUNT(1)  
	FROM t_hu_master WITH (NOLOCK)  
	WHERE location_id = @in_fork_id  
		AND wh_id = @in_wh_id  
   
	SELECT TOP 1  
		@out_hu_id = CASE @out_fork_lpn_count WHEN 1 THEN hu_id END,  
		@out_hu_type = [type]  
	FROM t_hu_master WITH (NOLOCK)  
	WHERE location_id = @in_fork_id  
		AND wh_id = @in_wh_id  
  
	SELECT @out_multi_item_flag = 1  
	FROM t_stored_item WITH (NOLOCK)  
	WHERE wh_id = @in_wh_id  
		AND location_id = @in_fork_id  
	HAVING COUNT(DISTINCT item_number) > 1  
  
	IF @out_multi_item_flag = 0   
	BEGIN  
		SELECT @out_multi_lot_flag = 1  
		FROM t_stored_item WITH (NOLOCK)  
		WHERE wh_id = @in_wh_id  
			AND location_id = @in_fork_id  
		GROUP BY item_number  
		HAVING COUNT(DISTINCT ISNULL(lot_number, '')) > 1  
  
		SELECT @out_multi_variant_flag = 1  
		FROM t_stored_item WITH (NOLOCK)  
		WHERE wh_id = @in_wh_id  
			AND location_id = @in_fork_id  
		GROUP BY item_number  
		HAVING COUNT(DISTINCT ISNULL(variant_code, '')) > 1  
  
		SELECT TOP 1  
			@out_item_number = sto.item_number,  
			@out_item_desc = itm.[description],  
			@out_lot_number = CASE @out_multi_lot_flag WHEN 0 THEN sto.lot_number END,  
			@out_lot_display = CASE WHEN @out_multi_lot_flag = 0 AND ISNULL(sto.lot_number, '') <> '' THEN LEFT('Lot:' + sto.lot_number, 20) END,  
			@out_variant_code = CASE @out_multi_variant_flag WHEN 0 THEN sto.variant_code END,  
			@out_variant_display = CASE WHEN @out_multi_variant_flag = 0 AND ISNULL(sto.variant_code, '') <> '' THEN LEFT('Jdx:' + sto.lot_number, 20) END,  
			@out_default_uom = ISNULL(iu.uom, 'EA'),  
			@out_conversion_factor = ISNULL(iu.conversion_factor, 1)  
		FROM t_stored_item sto WITH (NOLOCK)  
		INNER JOIN t_item_master itm WITH (NOLOCK)  
			ON sto.item_number = itm.item_number  
			AND sto.wh_id = itm.wh_id  
		LEFT OUTER JOIN t_item_uom iu WITH (NOLOCK)  
			ON itm.item_number = iu.item_number  
			AND itm.wh_id = iu.wh_id  
			AND itm.purchase_uom = iu.uom  
		WHERE sto.wh_id = @in_wh_id  
			AND sto.location_id = @in_fork_id  
	END  
  
	IF @in_flag_not_sugg_loc = 1   
	BEGIN  
	INSERT INTO t_exception_log  
	(
		[tran_type]  
		,[description]  
		,[exception_date]  
		,[exception_time]  
		,[employee_id]  
		,[wh_id]  
		,[entered_value]
		,[location_id]  
		,[item_number]
		,[lot_number] 
		,[hu_id]
		,control_number
		,[error_message]
	)  
	SELECT  
		@in_tran_type,  
		'Location not Suggested Location',  
		CONVERT(DATETIME,CONVERT(VARCHAR(10), GETDATE(),101)),  
		CONVERT(DATETIME,CONVERT(VARCHAR(8), GETDATE(),108)),  
		@in_employee_id,
		@in_wh_id, --BEW 20220519
		@in_location_id,  
		@in_location_id,  
		item_number, --BEW 20220519
		lot_number, --BEW 20220519
		hu_id, --BEW 20220519
		@in_tran_type, --BEW 20220519
		'Putaway Loc not Suggested Loc'
	FROM @sto t 
	END  
  
	--KNC 2/8/18 Create Exception log if put to a pickface and qty put exceeds max tollerance  
	IF ISNULL(@item_hu_indic, 'H') = 'I' AND @qty_moved + @fpk_current_qty > @max_qty  
	BEGIN  
		INSERT INTO t_exception_log(  
			tran_type  
			,[description]  
			,exception_date  
			,exception_time  
			,employee_id  
			,wh_id  
			,suggested_value  
			,entered_value  
			,location_id  
			,item_number  
			,hu_id  
			,quantity  
			,control_number  
			,error_message)  
		SELECT  
			'328',  
			'Putaway Put over Max', --description  
			GETDATE(),   
			GETDATE(),   
			@in_employee_id,  
			@in_wh_id,  
			@max_qty - @fpk_current_qty,  
			@qty_moved,  
			@in_location_id,  
			@in_item_number,  
			@in_hu_id,  
			@max_qty,  
			NULL,  
			'Opertunistic Replen over Max Tolerance'  
	END  
   
	--STS 20200529 - If any nevative inventory was removed notify host with adjustment transaction
	INSERT INTO t_tran_log_holding
	(	
		tran_type,
		[description],
		start_tran_date,
		start_tran_time,
		end_tran_date,
		end_tran_time,
		employee_id,
		wh_id,
		location_id,
		item_number,
		lot_number,
		variant_code,
		uom,
		tran_qty,
		elapsed_time,
		sys_device,
		calling_procedure,
		menu_process,
		reason_code,
		reason_description 
	)
	SELECT
		'851',
		'Adjust negative inventory', --description
		CONVERT(VARCHAR, @out_end_datetime, 101),		--start_tran_date,
		CONVERT(VARCHAR, @out_end_datetime, 108),		--start_tran_time,
		CONVERT(VARCHAR, @out_end_datetime, 101),		--start_tran_date,
		CONVERT(VARCHAR, @out_end_datetime, 108),		--start_tran_time,
		@in_employee_id,
		ds.wh_id,
		ds.location_id, --location_id
		ds.item_number, --item_number
		ds.lot_number,	--lot_number
		ds.variant_code, --variant_code
		ISNULL(iu.uom, 'EA'),	--uom,
		ds.actual_qty * -1,	--tran_qty,
		0,	--elapsed_time
		@in_device_id,
		OBJECT_NAME(@@PROCID),
		@in_menu_process,
		'NEG',
		''
	FROM @deleted_sto ds
	LEFT OUTER JOIN t_item_uom iu WITH (NOLOCK)
		ON ds.item_number = iu.item_number
		AND ds.wh_id = iu.wh_id
		AND iu.conversion_factor = 1
	WHERE ds.actual_qty < 0

	--If there was negative inventory create a cycle count
	IF @@ROWCOUNT > 0
	BEGIN
		-- Insert WKQ
		INSERT INTO t_work_q (wh_id, location_id, work_type, work_status, [description], [priority], workers_required, date_due, time_due)
		SELECT
			@in_wh_id,
			@in_location_id,
			'08',
			'U',
			'Cycle Count',
			'95',
			1,
			GETDATE(),
			GETDATE()
		WHERE NOT EXISTS 
		(	SELECT 1
			FROM t_work_q WITH (NOLOCK) 
			WHERE work_type = '08' 
				AND wh_id = @in_wh_id 
				AND location_id = @in_location_id 
				AND work_status IN ('A','U') )

		--Update priority if exists
		UPDATE t_work_q
		SET [priority] = '95'
		WHERE work_type = '08' 
			AND wh_id = @in_wh_id 
			AND location_id = @in_location_id 
			AND work_status = 'U'
	END
  
END TRY  
BEGIN CATCH  
    
	SELECT   
		@error_num = ERROR_NUMBER(),  
		@error_msg = CONVERT(NVARCHAR, ERROR_NUMBER())+' '+ERROR_MESSAGE()  
  
	IF @@TRANCOUNT > 0  
	BEGIN  
		ROLLBACK TRAN  
	END  
  
	SELECT @out_sysshort = LEFT('SQL Error ' + @error_num , 20)  
	RAISERROR(@error_msg, 0, 1)  
  
	IF @error_num = 1205 --Check for Deadlock  
	BEGIN  
		SET @out_deadlock_flag = 1  
		RETURN  
	END  
	ELSE  
		BEGIN  
		RAISERROR(@error_msg,18,1)  
		RETURN  
	END  

END CATCH  
  
EXITLABEL:  
   
	RETURN  
  
END  
  
  
  
  
GO
