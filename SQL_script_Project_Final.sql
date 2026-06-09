-- Перегляд вхідних даних для роботи

select * from project.games_paid_users limit 10

select * from project.games_payments limit 10


-- 1: Агрегуємо платежі до календарних місяців для кожного користувача
with monthly_revenue as (
    select
        DATE_TRUNC('month', payment_date)::date as payment_month,
        user_id,
        game_name,
        sum(revenue_amount_usd) as total_revenue
    from project.games_payments gp 
    group by payment_month, user_id, game_name
 ),
-- 2:За допомогою віконних функцій дивимося на місяць назад і місяць вперед для кожного користувача.
--Додаємо поняття минулий/наступний місяць оплати, календарні місяці, попереднє ревеню
settlement_months as (
    select 
        payment_month,
        user_id,
        game_name,
        total_revenue,
-- Розрахункові календарні місяці
        date(payment_month - interval '1 month') as previous_calendar_month,
        date(payment_month + interval '1 month') as next_calendar_month,
-- Віконні функції для аналізу історії платежів
        lag(total_revenue) over (partition by user_id order by payment_month) as previous_paid_month_revenue,
        lag(payment_month) over (partition by user_id order by payment_month) as previous_paid_month,
        lead(payment_month) over (partition by user_id order by payment_month) as next_paid_month
    from monthly_revenue
),
 -- 3: Застосування умов для метрик
classified_metrics as (
    select 
        s.payment_month,
        s.user_id,
        s.game_name,
        s.total_revenue,
        s.previous_paid_month,
        s.next_paid_month,
        s.previous_calendar_month,
        s.next_calendar_month,
        s.previous_paid_month_revenue,
-- Нові користувачі та New MRR
        case 
            when s.previous_paid_month is null then s.total_revenue  
        end as new_mrr,
        case 
            when s.previous_paid_month is null then 1 
        end as new_paid_users,
-- Експансія (Expansion MRR): юзер платив у минулому календарному місяці й сума зросла
        case  
            when s.previous_paid_month = s.previous_calendar_month 
                 and s.total_revenue > s.previous_paid_month_revenue 
            then s.total_revenue - s.previous_paid_month_revenue 
        end as expansion_revenue,
-- Скорочення (Contraction MRR): юзер платив у минулому календарному місяці й сума впала
        case 
            when s.previous_paid_month = s.previous_calendar_month 
                 and s.total_revenue < s.previous_paid_month_revenue 
            then s.total_revenue - s.previous_paid_month_revenue
        end as contraction_revenue,
-- Критерій Churn (відтоку) :
-- Якщо наступний платний місяць не дорівнює наступному календарному (або його взагалі немає), 
-- значить користувач після ЦЬОГО місяця йде у відтік.
           case 
            when s.next_paid_month is null 
                 or s.next_paid_month != s.next_calendar_month
            then s.total_revenue
        end as churned_revenue,
        case 
            when s.next_paid_month is null 
                 or s.next_paid_month != s.next_calendar_month
            then 1
        end as churned_users,
-- Базовий маркер активного платника для Tableau
        1 as paid_user
    from settlement_months s
)
--4: Фінальна вибірка зі збереженням структури та додаванням демографії для фільтрів
select
    c.payment_month as report_month,
    c.user_id,
    c.game_name,
    u.language,
    u.age,
    u.has_older_device_model,
    c.total_revenue as current_revenue,
    c.paid_user,
    c.new_paid_users,
    c.new_mrr,
    c.expansion_revenue,
    c.contraction_revenue,
    c.churned_revenue,
    c.churned_users
from classified_metrics c
left join project.games_paid_users u 
  ON c.user_id = u.user_id
order by report_month, c.user_id


