-- ================================================================
--  features/bloodlines_data.lua
--  Bloodlines world data and measured drop tables.
--
--  PROVENANCE. Everything in this file came out of a Zero Hub
--  workspace folder that rin supplied on 2026-12-28. None of it was
--  read out of the 1695 decompile, so none of it is confirmed
--  against this build. Treat every coordinate as a hint: the runtime
--  travels near it and then looks for the real Instance, and uses
--  the Instance. A coordinate alone never triggers an action.
--
--  The drop table is 229 recorded kills across 10 bosses. Rates
--  under about 20 kills are noise and are marked thin.
--
--  This file holds data and pure lookups only. It touches no remote,
--  builds no UI, and connects nothing. It must load before bloodlines.lua,
--  which reads FruitTrees through State.BloodlinesData to seed the fruit
--  roam, and before bloodlines_recovery.lua and bloodlines_sniper.lua, which
--  read RewardRooms and BossLoot. Every other table here is still unread by
--  any feature: NpcSpots, ShopSpots, Merchants, HostageSpots and
--  MissionBoards are surveys waiting for a caller, not live inputs.
-- ================================================================

return function(State, Tabs, Services, Library)

local D = {}

D.SOURCE     = 'Zero Hub workspace, 2026-12-28'
D.VERIFIED   = false  -- nothing here was cross-checked against the dump
D.KILLS      = 229    -- the sample the drop table rests on
D.THIN_KILLS = 20     -- below this, a rate is not worth believing

-- Reward rooms: where a boss's rewards appear once it is down. Three of the
-- fourteen are tailed beasts, which is what makes this worth having.
D.RewardRooms = {
    ['Barbarit']               = Vector3.new(-1032.6, 259.9, -1413.8),
    ['ChakraKnight']           = Vector3.new(2831.3, -126.4, -1153.3),
    ['Gaara']                  = Vector3.new(5883.0, -173.0, 761.0),
    ['Haku Boss']              = Vector3.new(-3787.6, -239.5, -9720.8),
    ['Hyuga Boss']             = Vector3.new(-675.4, -360.8, -728.7),
    ['Isobu']                  = Vector3.new(-3574.0, -389.5, -767.1),
    ['LavaSnake']              = Vector3.new(2396.2, -549.9, -13982.2),
    ['Lavarossa']              = Vector3.new(-500.2, -315.0, -193.0),
    -- Measured in rin's own client, not handed over with the rest of this
    -- table. The value here was 1527.2, -536.9, 727.3, which is 37.62 studs
    -- out: close enough to be the same spawn, far enough to land beside the
    -- boss rather than on it.
    -- [world_1798534348.rbxlx | place 10266164381 | 2026-12-29 | PrimaryPart
    --  referent 22343 HumanoidRootPart, Model with a Humanoid, MaxHealth 1000]
    ['Manda']                  = Vector3.new(1564.8162, -533.5002, 720.9486),
    ['Matatabi']               = Vector3.new(302.9, -148.5, -2724.0),
    ['Samurai']                = Vector3.new(4609.6, 11.7, -10094.3),
    ['Shukaku']                = Vector3.new(1945.7, -126.4, -1212.7),
    ['Tairock']                = Vector3.new(-121.5, -217.0, -1071.5),
    ['WoodenGolem']            = Vector3.new(-4704.3, 335.3, -2941.3),
}

-- Measured drop counts over 229 kills. rate is drops divided by kills, so a
-- value above 1 means the boss drops several of that item per kill.
D.BossLoot = {
    ['Lava Snake'] = {
        kills = 76, items = 915, perKill = 12.04,
        drops = {
            ['Black Flame Gem']          = 103,
            ['Spark Gem']                = 103,
            ['Aqua Gem']                 = 97,
            ['Ice Gem']                  = 95,
            ['Poison Gem']               = 92,
            ['Ground Gem']               = 91,
            ['Wind Gem']                 = 86,
            ['Flame Gem']                = 81,
            ['Life Up Fruit']            = 17,
            ['Summoning Scroll']         = 15,
            ['Gold Enclosed Ring']       = 13,
            ['Mastery Scroll']           = 11,
            ['Candy Cane']               = 11,
            ['Scalpel']                  = 11,
            ['Silver Enclosed Ring']     = 10,
            ['Gold Ring']                = 10,
            ['Silver Ring']              = 9,
            ['Silver Bracelet']          = 8,
            ['Extraction Spoon']         = 6,
            ['Silver Necklace']          = 6,
            ['Gold Bracelet']            = 5,
            ['Cracked Mask']             = 5,
            ['Memory Soul']              = 5,
            ['Lava Snakeskin']           = 4,
            ['Gold Necklace']            = 3,
            ['Mysterious Eyes']          = 3,
            ['Trait Scroll']             = 3,
            ['Ring Schematics']          = 3,
            ['Raijin Schematics']        = 2,
            ['Byakugan Eyes']            = 2,
            ['Staff Schematics']         = 2,
            ['Ring Of Favor']            = 1,
            ['Sharingan Eyes']           = 1,
            ['Ring Of Vampirism']        = 1,
        },
    },
    ['The Ringed Samurai'] = {
        kills = 24, items = 251, perKill = 10.46,
        drops = {
            ['Wind Gem']                 = 34,
            ['Spark Gem']                = 27,
            ['Ground Gem']               = 23,
            ['Poison Gem']               = 22,
            ['Aqua Gem']                 = 22,
            ['Black Flame Gem']          = 21,
            ['Ice Gem']                  = 20,
            ['Flame Gem']                = 17,
            ['Life Up Fruit']            = 5,
            ['Silver Bracelet']          = 5,
            ['Scalpel']                  = 5,
            ['Silver Enclosed Ring']     = 5,
            ['Mastery Scroll']           = 4,
            ['Candy Cane']               = 4,
            ['Silver Ring']              = 3,
            ['Gold Ring']                = 3,
            ['Gold Enclosed Ring']       = 3,
            ['Trait Scroll']             = 3,
            ['Fruit Of Forgetfulness']   = 3,
            ['Gold Bracelet']            = 3,
            ['Gold Necklace']            = 3,
            ['Ring Of Vitality']         = 2,
            ['Memory Soul']              = 2,
            ['Ring Schematics']          = 2,
            ['Silver Necklace']          = 2,
            ['Samurai Soul']             = 1,
            ['Bloodbite Ring']           = 1,
            ['Extraction Spoon']         = 1,
            ['Summoning Scroll']         = 1,
            ['Progression Soul']         = 1,
            ['Chakra Fruit']             = 1,
            ['Lava Snakeskin']           = 1,
            ['Ring Of Infusion']         = 1,
        },
    },
    ['Haku Boss'] = {
        kills = 23, items = 297, perKill = 12.91,
        drops = {
            ['Ground Gem']               = 40,
            ['Flame Gem']                = 38,
            ['Black Flame Gem']          = 36,
            ['Spark Gem']                = 35,
            ['Wind Gem']                 = 31,
            ['Ice Gem']                  = 29,
            ['Aqua Gem']                 = 24,
            ['Poison Gem']               = 19,
            ['Silver Necklace']          = 8,
            ['Progression Soul']         = 6,
            ['Life Up Fruit']            = 4,
            ['Gold Ring']                = 3,
            ['Ice Wraps']                = 3,
            ['Gold Enclosed Ring']       = 3,
            ['Scalpel']                  = 3,
            ['Fruit Of Forgetfulness']   = 2,
            ['Candy Cane']               = 2,
            ['Memory Soul']              = 2,
            ['Silver Ring']              = 1,
            ['Gold Bracelet']            = 1,
            ['Summoning Scroll']         = 1,
            ['Ring Of Vitality']         = 1,
            ['Gold Necklace']            = 1,
            ['Trait Scroll']             = 1,
            ['Silver Bracelet']          = 1,
            ['Ice Heart']                = 1,
            ['Chakra Fruit']             = 1,
        },
    },
    ['Wooden Golem'] = {
        kills = 22, items = 319, perKill = 14.50,
        drops = {
            ['Poison Gem']               = 40,
            ['Ice Gem']                  = 36,
            ['Flame Gem']                = 36,
            ['Black Flame Gem']          = 34,
            ['Wind Gem']                 = 34,
            ['Ground Gem']               = 32,
            ['Aqua Gem']                 = 31,
            ['Spark Gem']                = 30,
            ['Candy Cane']               = 16,
            ['Progression Soul']         = 4,
            ['Silver Enclosed Ring']     = 3,
            ['Scalpel']                  = 3,
            ['Gold Bracelet']            = 2,
            ['Summoning Scroll']         = 2,
            ['Mastery Scroll']           = 2,
            ['Gold Ring']                = 2,
            ['Festive Cracker']          = 2,
            ['Gold Enclosed Ring']       = 2,
            ['Chakra Heart']             = 2,
            ['Gold Necklace']            = 2,
            ['Fruit Of Forgetfulness']   = 1,
            ['Silver Necklace']          = 1,
            ['Life Up Fruit']            = 1,
            ['Silver Bracelet']          = 1,
        },
    },
    ['Manda'] = {
        kills = 20, items = 161, perKill = 8.05,
        drops = {
            ['Wind Gem']                 = 21,
            ['Spark Gem']                = 21,
            ['Ice Gem']                  = 20,
            ['Ground Gem']               = 17,
            ['Flame Gem']                = 15,
            ['Poison Gem']               = 15,
            ['Candy Cane']               = 14,
            ['Black Flame Gem']          = 14,
            ['Aqua Gem']                 = 11,
            ['Mastery Scroll']           = 4,
            ['Silver Necklace']          = 2,
            ['Scalpel']                  = 2,
            ['Sharingan Eyes']           = 1,
            ['Snakeskin']                = 1,
            ['Gold Enclosed Ring']       = 1,
            ['Silver Bracelet']          = 1,
            ['Life Up Fruit']            = 1,
        },
    },
    ['Chakra Knight'] = {
        kills = 18, items = 126, perKill = 7.00,
        drops = {
            ['Poison Gem']               = 18,
            ['Ground Gem']               = 18,
            ['Black Flame Gem']          = 17,
            ['Aqua Gem']                 = 14,
            ['Wind Gem']                 = 12,
            ['Flame Gem']                = 12,
            ['Spark Gem']                = 9,
            ['Chakra Heart']             = 9,
            ['Ice Gem']                  = 7,
            ['Fruit Of Forgetfulness']   = 3,
            ['Silver Enclosed Ring']     = 3,
            ['Silver Necklace']          = 2,
            ['Summoning Scroll']         = 1,
            ['Progression Soul']         = 1,
        },
    },
    ['Barbarit The Rose'] = {
        kills = 16, items = 91, perKill = 5.69,
        drops = {
            ['Poison Gem']               = 17,
            ['Barbarit Wraps']           = 16,
            ['Spark Gem']                = 10,
            ['Aqua Gem']                 = 10,
            ['Flame Gem']                = 8,
            ['Ground Gem']               = 7,
            ['Wind Gem']                 = 6,
            ['Ice Gem']                  = 5,
            ['Black Flame Gem']          = 3,
            ['Fruit Of Forgetfulness']   = 1,
            ['Silver Necklace']          = 1,
            ['Gold Bracelet']            = 1,
            ['Summoning Scroll']         = 1,
            ['Gold Necklace']            = 1,
            ['Life Up Fruit']            = 1,
            ['Trait Scroll']             = 1,
            ['Scalpel']                  = 1,
            ['Memory Soul']              = 1,
        },
    },
    ['Lavarossa'] = {
        kills = 13, items = 110, perKill = 8.46,
        drops = {
            ['Black Flame Gem']          = 15,
            ['Flame Gem']                = 13,
            ['Poison Gem']               = 13,
            ['Aqua Gem']                 = 13,
            ['Ice Gem']                  = 12,
            ['Spark Gem']                = 10,
            ['Wind Gem']                 = 8,
            ['Ground Gem']               = 8,
            ['Scalpel']                  = 3,
            ['Silver Necklace']          = 2,
            ['Summoning Scroll']         = 2,
            ['Candy Cane']               = 2,
            ['Silver Ring']              = 1,
            ['Festive Cracker']          = 1,
            ['Life Up Fruit']            = 1,
            ['Progression Soul']         = 1,
            ['Silver Bracelet']          = 1,
            ['Gold Enclosed Ring']       = 1,
            ['Memory Soul']              = 1,
            ['Mysterious Eyes']          = 1,
            ['Fruit Of Forgetfulness']   = 1,
        },
    },
    ['Hyuga Boss'] = {
        kills = 9, items = 112, perKill = 12.44,
        drops = {
            ['Spark Gem']                = 15,
            ['Poison Gem']               = 14,
            ['Flame Gem']                = 14,
            ['Black Flame Gem']          = 13,
            ['Ground Gem']               = 13,
            ['Aqua Gem']                 = 13,
            ['Wind Gem']                 = 12,
            ['Ice Gem']                  = 11,
            ['Memory Soul']              = 4,
            ['Progression Soul']         = 1,
            ['Silver Necklace']          = 1,
            ['Silver Enclosed Ring']     = 1,
        },
    },
    ['Tairock'] = {
        kills = 8, items = 36, perKill = 4.50,
        drops = {
            ['Broken Leaf Armor']        = 7,
            ['Ground Gem']               = 5,
            ['Black Flame Gem']          = 5,
            ['Poison Gem']               = 4,
            ['Wind Gem']                 = 3,
            ['Flame Gem']                = 3,
            ['Spark Gem']                = 2,
            ['Aqua Gem']                 = 2,
            ['Fighter\'s Wraps']         = 1,
            ['Progression Soul']         = 1,
            ['Ice Gem']                  = 1,
            ['Mastery Scroll']           = 1,
            ['Life Up Fruit']            = 1,
        },
    },
}

-- Named NPC positions. A coordinate is a hint: the runtime looks for the real
-- model near it and uses the model, never the coordinate alone.
D.NpcSpots = {
    ['Akatsuki Leader']              = Vector3.new(-2608.7, -188.7, -1427.2),
    ['Aki']                          = Vector3.new(1883.7, -36.3, 1265.5),
    ['Arena Totem']                  = Vector3.new(1585.4, -275.8, 281.4),
    ['Arkoromo']                     = Vector3.new(8801.5, -308.6, -5.3),
    ['Arkoromo Shadow']              = Vector3.new(1808.8, -30.5, 491.9),
    ['Avalanche']                    = Vector3.new(-2652.9, -4.4, -2595.2),
    ['Ay']                           = Vector3.new(2898.8, 197.2, -714.1),
    ['Basalt Prisoner']              = Vector3.new(-815.1, -126.3, -501.2),
    ['Beast Tamer']                  = Vector3.new(644.5, -78.5, -329.5),
    ['Bob']                          = Vector3.new(119.7, -15.4, -1308.5),
    ['Bugs Specialist']              = Vector3.new(-121.4, 210.9, -2115.2),
    ['Chakra Knight']                = Vector3.new(2659.5, -118.7, -1057.8),
    ['Chakra Man']                   = Vector3.new(468.4, 27.4, -314.7),
    ['Chef']                         = Vector3.new(2079.9, -108.3, 1026.6),
    ['Chief Ian Trapp, Former Kage'] = Vector3.new(-3229.1, -39.1, -5029.0),
    ['Chief Ian Trapp, Snow\'s Protector'] = Vector3.new(-3229.1, -39.1, -5029.0),
    ['Chief Xavier Td, Rain\'s Protector'] = Vector3.new(-2531.9, -85.3, 354.4),
    ['Chieftess Kushina Lanadelreyy, Durana\'s Protector'] = Vector3.new(2077.4, -9.6, 1225.1),
    ['Chino']                        = Vector3.new(-3722.3, 84.2, -3834.0),
    ['Choji']                        = Vector3.new(554.0, -48.6, -297.3),
    ['Combat Instructor']            = Vector3.new(-243.5, -66.1, 817.5),
    ['Crabuto']                      = Vector3.new(201.5, -278.0, 246.4),
    ['Cratos']                       = Vector3.new(-624.8, -218.1, 889.0),
    ['Danzo']                        = Vector3.new(3847.3, 51.5, -11098.5),
    ['Durana Kage']                  = Vector3.new(2077.4, -9.6, 1225.1),
    ['Durana Sensei']                = Vector3.new(2079.7, -11.8, 1172.5),
    ['Eldest Elder']                 = Vector3.new(-671.5, -101.4, -669.4),
    ['Food Merchant']                = Vector3.new(1887.4, -36.3, 1312.9),
    ['Frostrock']                    = Vector3.new(-121.0, -207.0, -1071.4),
    ['Frosty Cratos']                = Vector3.new(-624.8, -218.1, 889.0),
    ['Gaara']                        = Vector3.new(5886.7, -172.2, 699.0),
    ['Gai Redhood, Rain\'s Protector'] = Vector3.new(-2531.9, -85.3, 354.4),
    ['Gamastuck']                    = Vector3.new(-360.7, -210.7, -838.5),
    ['Haku Boss']                    = Vector3.new(-3827.5, -228.0, -9704.0),
    ['Hyuga Boss']                   = Vector3.new(-674.9, -359.0, -773.0),
    ['Hyuga Elder']                  = Vector3.new(-703.7, 238.5, -694.8),
    ['Ice Mirror']                   = Vector3.new(-2474.9, 163.0, -3073.1),
    ['InnKeeper']                    = Vector3.new(-2463.3, -141.3, -1425.2),
    ['Ino']                          = Vector3.new(-320.0, 91.0, -475.5),
    ['Isobu']                        = Vector3.new(-3456.0, -372.2, -788.5),
    ['Julian Hawkemdownboi, Rain\'s Protector'] = Vector3.new(-2531.9, -85.3, 354.4),
    ['Keytora']                      = Vector3.new(-523.8, -222.8, -777.4),
    ['Kurenai']                      = Vector3.new(34.9, -42.0, -130.2),
    ['Lady Chef']                    = Vector3.new(-323.5, 107.6, 203.0),
    ['Lavaroldy']                    = Vector3.new(-143.4, -115.6, 209.6),
    ['Lightning Tablet']             = Vector3.new(1151.6, -174.8, 434.0),
    ['Matatabi']                     = Vector3.new(308.2, -122.5, -2710.0),
    ['Medic']                        = Vector3.new(1968.1, -121.5, 1002.8),
    ['Meditating Monk']              = Vector3.new(152.1, -68.7, -1618.3),
    ['Mei, Sorythia\'s Protector']   = Vector3.new(7.5, 4.2, -395.0),
    ['Merchant']                     = Vector3.new(1956.6, -35.3, 1290.0),
    ['Might Guy']                    = Vector3.new(-4586.7, 376.0, -4543.0),
    ['Mizuli']                       = Vector3.new(-2383.9, -87.6, 547.3),
    ['OutKeeper']                    = Vector3.new(-3850.1, 68.4, -2712.9),
    ['Rain Kage']                    = Vector3.new(-2531.9, -85.3, 354.4),
    ['Rain Sensei']                  = Vector3.new(-2474.1, -87.5, 309.5),
    ['Rasa']                         = Vector3.new(2207.2, -123.6, 904.4),
    ['Ringo']                        = Vector3.new(2836.0, 132.5, -11240.3),
    ['Rinnekyou']                    = Vector3.new(2659.5, 187.9, -9889.6),
    ['Rock Out']                     = Vector3.new(7.5, 4.2, -395.0),
    ['Rock Out, Guardian of Sorythia'] = Vector3.new(7.5, 4.2, -395.0),
    ['Rogue Accountant']             = Vector3.new(-2439.0, -184.7, -1515.2),
    ['Rogue Chef']                   = Vector3.new(-2471.9, -188.8, -1645.7),
    ['Rogue Food Merchant']          = Vector3.new(-2468.3, -188.7, -1436.4),
    ['Rogue Medic']                  = Vector3.new(-2443.7, -188.8, -1645.7),
    ['Rogue Mello Guard']            = Vector3.new(-2123.6, -32.0, -2191.3),
    ['Rogue Merchant']               = Vector3.new(-2442.8, -188.8, -1436.6),
    ['Rooted Man']                   = Vector3.new(-4762.1, 343.4, -2931.4),
    ['Sai, Guardian of Durana']      = Vector3.new(2077.4, -9.6, 1225.1),
    ['Sami']                         = Vector3.new(1842.0, -87.6, 1348.3),
    ['Sauna Accountant']             = Vector3.new(-4019.5, 72.4, -2776.6),
    ['Sauna Keeper']                 = Vector3.new(-3999.0, 53.9, -2767.1),
    ['Shukaku2']                     = Vector3.new(5916.8, -142.1, 699.9),
    ['Silent Lotus']                 = Vector3.new(-4689.7, 323.0, -3172.8),
    ['Snow Gate Guard']              = Vector3.new(-2570.1, -93.7, -2337.8),
    ['Snow Kage']                    = Vector3.new(-3229.1, -39.1, -5029.0),
    ['Snow Sensei']                  = Vector3.new(-3213.7, -41.3, -5037.4),
    ['Sorythia Kage']                = Vector3.new(7.5, 4.2, -395.0),
    ['Sorythia Sensei']              = Vector3.new(-1.6, 2.0, -394.0),
    ['Stone Tablet']                 = Vector3.new(93.9, -83.3, -517.6),
    ['Sword Of Mello']               = Vector3.new(-49.0, 142.6, -2399.0),
    ['Tairock']                      = Vector3.new(-121.0, -207.0, -1071.4),
    ['Temari sims']                  = Vector3.new(-2608.7, -188.7, -1427.2),
    ['Temari sims, Former Akatsuki Leader'] = Vector3.new(-2608.7, -188.7, -1427.2),
    ['Temari sims, The Feared One']  = Vector3.new(-2608.7, -188.7, -1427.2),
    ['The 1st Zetsu']                = Vector3.new(621.9, 32.4, -1504.6),
    ['The 2nd Zetsu']                = Vector3.new(-2113.2, -170.0, -1381.8),
    ['The 3rd Zetsu']                = Vector3.new(2601.6, -82.3, -768.4),
    ['The 4th Zetsu']                = Vector3.new(-2423.8, -173.4, 485.2),
    ['The Banker']                   = Vector3.new(1880.0, -123.6, 924.3),
    ['The Barbarian']                = Vector3.new(-600.6, -128.0, -92.6),
    ['The Bedouin']                  = Vector3.new(1475.1, -125.3, 119.0),
    ['The Bitter Brewer']            = Vector3.new(-3353.5, 251.8, -2808.5),
    ['The Blacksmith']               = Vector3.new(-26.4, 210.7, -2495.5),
    ['The Cunning Collector']        = Vector3.new(-630.6, -173.8, -427.6),
    ['The Dazzling Dyer']            = Vector3.new(103.5, -45.2, -761.6),
    ['The Deprived Damsel']          = Vector3.new(-893.8, -41.0, 381.4),
    ['The Earthly Explorer']         = Vector3.new(1152.1, -124.1, 322.8),
    ['The Exiled Kunoichi']          = Vector3.new(-358.5, 32.3, -1669.0),
    ['The Fashioneer']               = Vector3.new(2213.6, 4.5, 1048.0),
    ['The Frosted Barbarian']        = Vector3.new(-600.6, -128.0, -92.6),
    ['The Frosty Facilitator']       = Vector3.new(-3537.8, -14.9, -3643.1),
    ['The Frozen Specialist']        = Vector3.new(-2482.2, 157.7, -3073.4),
    ['The Iron Spirit']              = Vector3.new(8801.0, -305.5, -79.8),
    ['The Jobless Farmer']           = Vector3.new(1804.4, -125.3, 1113.0),
    ['The Judicious Jailor']         = Vector3.new(542.0, -48.6, -347.6),
    ['The Lavasmith']                = Vector3.new(3728.7, 139.4, -11304.3),
    ['The Mysterious Man']           = Vector3.new(-756.5, 189.3, -786.1),
    ['The Nonchalant Ninja']         = Vector3.new(-4664.9, 323.0, -3120.7),
    ['The Notorious Negotiator']     = Vector3.new(715.9, 53.4, -348.5),
    ['The Pale Pathfinder']          = Vector3.new(-3367.0, 252.7, -2810.0),
    ['The Poorly Traveller']         = Vector3.new(-158.1, 85.8, -808.0),
    ['The Precocious Portalhopper']  = Vector3.new(-1531.7, 30.2, -1752.4),
    ['The Ramen Ronin']              = Vector3.new(-3373.7, 252.5, -2836.2),
    ['The Reanimated Reaver']        = Vector3.new(2646.5, 2.8, -10547.3),
    ['The Redsmith']                 = Vector3.new(-29.2, 101.5, -2152.1),
    ['The Sacrificial Seer']         = Vector3.new(-3944.0, 27.9, -3169.4),
    ['The Scarlet Slowcoach']        = Vector3.new(217.1, -45.1, -809.8),
    ['The Skills Specialist']        = Vector3.new(329.3, 130.8, -1966.6),
    ['The Slithering Sannin']        = Vector3.new(87.0, -246.0, 352.7),
    ['The Spinebreaker']             = Vector3.new(-703.0, -246.0, -214.3),
    ['The Stranded Sharkman']        = Vector3.new(-93.4, -38.8, -234.2),
    ['The Stray Shepherd']           = Vector3.new(-4088.2, 247.6, -2703.3),
    ['The Stunning Stylist']         = Vector3.new(103.4, -45.2, -902.5),
    ['The Summoner']                 = Vector3.new(-549.4, -223.7, -689.6),
    ['The Swordsman']                = Vector3.new(-273.5, -219.0, 856.5),
    ['The Tempest Tutor']            = Vector3.new(-634.0, -120.5, -1155.0),
    ['The True Sharkman']            = Vector3.new(-1178.4, -301.0, 634.7),
    ['The Useless Kunoichi']         = Vector3.new(-580.8, -216.0, 336.0),
    ['The Waning Kimono']            = Vector3.new(3781.8, 170.3, -11094.6),
    ['The Whispering Defector']      = Vector3.new(-4689.8, 323.0, -3138.0),
    ['The Wise Tree']                = Vector3.new(-3124.4, 213.6, -3471.5),
    ['Third Kazekage']               = Vector3.new(4019.2, -128.0, -154.2),
    ['Training Instructor']          = Vector3.new(-272.5, -66.1, 817.5),
    ['Undead Cook']                  = Vector3.new(35.7, -41.9, -249.8),
    ['Uzumaki Heirloom']             = Vector3.new(-639.3, -169.2, 351.9),
    ['Wooden Golem']                 = Vector3.new(-4679.5, 364.2, -2935.5),
}

D.FruitTrees = {
    Vector3.new(-1665.0, 98.0, -1520.0),
    Vector3.new(-1362.0, 45.0, -1836.0),
    Vector3.new(-1752.0, 94.0, -1929.0),
    Vector3.new(-1544.0, 45.0, -1911.0),
    Vector3.new(-1232.0, 118.0, -1780.0),
    Vector3.new(-1159.0, 89.0, -2005.0),
    Vector3.new(-2081.0, -141.0, -1673.0),
    Vector3.new(-839.0, -121.0, 82.0),
    Vector3.new(-1953.0, -145.0, -1396.0),
    Vector3.new(-1351.0, 44.0, -2081.0),
    Vector3.new(-490.0, -100.0, 43.0),
    Vector3.new(-638.0, 17.0, 66.0),
    Vector3.new(-896.0, 342.0, -2126.0),
    Vector3.new(-2064.0, 134.0, -2319.0),
    Vector3.new(-1435.0, 125.0, -2319.0),
    Vector3.new(-2476.0, -126.0, -2344.0),
    Vector3.new(-1894.0, 125.0, -2431.0),
    Vector3.new(-674.0, 152.0, -1567.0),
    Vector3.new(-744.0, 278.0, -726.0),
    Vector3.new(-1286.0, 125.0, -2492.0),
    Vector3.new(-677.0, 342.0, -2104.0),
    Vector3.new(-690.0, 58.0, -1996.0),
    Vector3.new(125.0, 7.0, 9.0),
    Vector3.new(-63.0, 48.0, 1.0),
    Vector3.new(-808.0, 85.0, 292.0),
    Vector3.new(-684.0, -129.0, 769.0),
    Vector3.new(-794.0, 147.0, 266.0),
    Vector3.new(-628.0, 40.0, 213.0),
    Vector3.new(-607.0, 75.0, 336.0),
    Vector3.new(369.0, -75.0, 668.0),
    Vector3.new(-616.0, 12.0, 219.0),
    Vector3.new(-619.0, 17.0, 361.0),
    Vector3.new(-402.0, -79.0, 588.0),
    Vector3.new(-308.0, 19.0, 12.0),
    Vector3.new(-708.0, -187.0, 756.0),
    Vector3.new(-513.0, -200.0, 731.0),
    Vector3.new(-277.0, 22.0, -184.0),
    Vector3.new(-388.0, -205.0, 792.0),
    Vector3.new(-528.0, -116.0, -281.0),
    Vector3.new(-192.0, -32.0, 870.0),
    Vector3.new(-157.0, 55.0, -136.0),
    Vector3.new(-166.0, 48.0, 3.0),
    Vector3.new(-314.0, 48.0, -378.0),
    Vector3.new(-320.0, 65.0, -425.0),
    Vector3.new(-139.0, 118.0, -451.0),
    Vector3.new(-117.0, -10.0, -281.0),
    Vector3.new(-105.0, -18.0, -221.0),
    Vector3.new(-56.0, -192.0, 382.0),
    Vector3.new(-142.0, -158.0, 592.0),
    Vector3.new(-78.0, -11.0, -413.0),
    Vector3.new(-71.0, 12.0, 16.0),
    Vector3.new(-59.0, -199.0, 925.0),
    Vector3.new(-42.0, -33.0, -283.0),
    Vector3.new(-570.0, 101.0, -592.0),
    Vector3.new(-14.0, 120.0, -581.0),
    Vector3.new(96.0, -23.0, -377.0),
    Vector3.new(47.0, -32.0, -203.0),
    Vector3.new(100.0, 32.0, 225.0),
    Vector3.new(168.0, 109.0, -560.0),
    Vector3.new(126.0, -24.0, -177.0),
    Vector3.new(165.0, 44.0, -148.0),
    Vector3.new(-89.0, -118.0, -694.0),
    Vector3.new(-627.0, -93.0, -720.0),
    Vector3.new(-222.0, 90.0, -717.0),
    Vector3.new(238.0, 92.0, -234.0),
    Vector3.new(208.0, 74.0, -74.0),
    Vector3.new(241.0, -192.0, 1003.0),
    Vector3.new(351.0, -157.0, 703.0),
    Vector3.new(28.0, 121.0, -888.0),
    Vector3.new(-532.0, 141.0, -945.0),
    Vector3.new(382.0, -206.0, 928.0),
    Vector3.new(-520.0, 196.0, -968.0),
    Vector3.new(-651.0, 78.0, 92.0),
    Vector3.new(1761.0, -115.0, 154.0),
    Vector3.new(1559.0, -117.0, 6.0),
    Vector3.new(-36.0, 172.0, -593.0),
    Vector3.new(160.0, 146.0, -544.0),
    Vector3.new(-572.0, 57.0, -1364.0),
    Vector3.new(-394.0, -176.0, 804.0),
    Vector3.new(-1555.0, 94.0, -1891.0),
    Vector3.new(-303.0, 57.0, -1791.0),
    Vector3.new(-74.0, 59.0, -1571.0),
    Vector3.new(-1731.0, 142.0, -1918.0),
    Vector3.new(328.0, 149.0, -1732.0),
    Vector3.new(100.0, 342.0, -1931.0),
    Vector3.new(-120.0, 64.0, -1351.0),
    Vector3.new(-427.0, 158.0, -2227.0),
    Vector3.new(-476.0, -39.0, 17.0),
    Vector3.new(-334.0, 81.0, -1.0),
    Vector3.new(-469.0, 301.0, -2138.0),
    Vector3.new(399.0, 102.0, -2077.0),
    Vector3.new(95.0, 58.0, 236.0),
    Vector3.new(-120.0, 216.0, -2037.0),
    Vector3.new(347.0, 105.0, -1723.0),
    Vector3.new(82.0, 260.0, -1896.0),
    Vector3.new(-306.0, 187.0, -456.0),
    Vector3.new(159.0, 73.0, -136.0),
    Vector3.new(418.0, 89.0, -2066.0),
    Vector3.new(452.0, 57.0, -1521.0),
    Vector3.new(-2050.0, 196.0, -2344.0),
    Vector3.new(-2093.0, -89.0, -1651.0),
    Vector3.new(-2214.0, -11.0, -3144.0),
    Vector3.new(250.0, 121.0, -227.0),
    Vector3.new(12.0, 158.0, -896.0),
    Vector3.new(-2475.0, -105.0, -2536.0),
    Vector3.new(85.0, 3.0, -383.0),
    Vector3.new(-108.0, 120.0, -1375.0),
    Vector3.new(-2052.0, -11.0, -3264.0),
    Vector3.new(-2928.0, 65.0, -3118.0),
    Vector3.new(-591.0, 101.0, -1373.0),
    Vector3.new(-403.0, -109.0, 588.0),
    Vector3.new(214.0, 103.0, -86.0),
    Vector3.new(230.0, -144.0, 1023.0),
    Vector3.new(462.0, 101.0, -1539.0),
    Vector3.new(-693.0, 235.0, -1532.0),
    Vector3.new(-1676.0, 146.0, -1500.0),
    Vector3.new(-51.0, -162.0, 909.0),
    Vector3.new(-313.0, 101.0, -1772.0),
    Vector3.new(572.0, 71.0, -1734.0),
    Vector3.new(388.0, -180.0, 917.0),
    Vector3.new(-106.0, 251.0, -2029.0),
    Vector3.new(-700.0, 103.0, -1976.0),
    Vector3.new(-528.0, -164.0, 723.0),
    Vector3.new(-1382.0, 94.0, -1847.0),
    Vector3.new(-137.0, -131.0, 580.0),
    Vector3.new(-668.0, 386.0, -2123.0),
    Vector3.new(-1341.0, 90.0, -2101.0),
    Vector3.new(-214.0, 127.0, -733.0),
    Vector3.new(-764.0, 331.0, -737.0),
    Vector3.new(600.0, 138.0, -1719.0),
    Vector3.new(135.0, 53.0, -11.0),
    Vector3.new(-1914.0, 172.0, -2441.0),
    Vector3.new(-147.0, 101.0, -155.0),
    Vector3.new(-292.0, 58.0, -192.0),
    Vector3.new(-95.0, 8.0, -215.0),
    Vector3.new(-593.0, 155.0, -604.0),
    Vector3.new(-1221.0, 166.0, -1801.0),
    Vector3.new(-127.0, 170.0, -473.0),
    Vector3.new(-309.0, 73.0, -389.0),
    Vector3.new(-1434.0, 172.0, -2305.0),
    Vector3.new(-94.0, 107.0, -1581.0),
    Vector3.new(-447.0, 204.0, -2238.0),
    Vector3.new(-494.0, 361.0, -2151.0),
    Vector3.new(-3433.0, 242.0, -2953.0),
    Vector3.new(-3804.0, 228.0, -2824.0),
    Vector3.new(-3827.0, 230.0, -3227.0),
    Vector3.new(-3598.0, 64.0, -3083.0),
    Vector3.new(-3658.0, -23.0, -3425.0),
    Vector3.new(2627.0, -25.0, -780.0),
    Vector3.new(2745.0, -106.0, -694.0),
    Vector3.new(3003.0, -106.0, -1013.0),
    Vector3.new(3091.0, -89.0, -635.0),
    Vector3.new(2938.0, -53.0, -729.0),
    Vector3.new(-828.0, -93.0, 88.0),
    Vector3.new(-520.0, -80.0, -296.0),
    Vector3.new(-89.0, -167.0, -694.0),
    Vector3.new(-151.0, 81.0, 10.0),
    Vector3.new(-36.0, -143.0, 392.0),
    Vector3.new(-520.0, -127.0, 43.0),
    Vector3.new(-179.0, 29.0, 845.0),
    Vector3.new(-1266.0, 172.0, -2481.0),
    Vector3.new(-2231.0, 29.0, -3152.0),
    Vector3.new(-1934.0, -99.0, -1386.0),
    Vector3.new(-906.0, 386.0, -2108.0),
    Vector3.new(-1139.0, 136.0, -1995.0),
    Vector3.new(-4265.0, 319.0, -4409.0),
    Vector3.new(-4642.0, 472.0, -4379.0),
    Vector3.new(-4078.0, 265.0, -4390.0),
    Vector3.new(-428.0, 38.0, 637.0),
    Vector3.new(-3632.0, 167.0, -4769.0),
    Vector3.new(-3768.0, 213.0, -4733.0),
    Vector3.new(-4381.0, 355.0, -4682.0),
    Vector3.new(-4580.0, 463.0, -4681.0),
    Vector3.new(-3637.0, 63.0, -3104.0),
    Vector3.new(2753.0, -70.0, -710.0),
}

-- Shop stock: which item is sold where. Several shops can sell the same item.
D.ShopSpots = {
    ['Adamantine Staff']           = { Vector3.new(-162.0, -220.0, 887.0) },
    ['Akatsuki Cloak']             = { Vector3.new(-2620.0, -189.0, -1652.0) },
    ['Akatsuki Hat']               = { Vector3.new(-2620.0, -189.0, -1647.0) },
    ['Akatsuki Leader']            = { Vector3.new(-2620.0, -189.0, -1433.0) },
    ['Anbu']                       = { Vector3.new(-2499.0, -37.0, 352.0), Vector3.new(40.0, 2.0, -464.0), Vector3.new(-2958.0, 43.0, -5071.0), Vector3.new(2096.0, -52.0, 1197.0) },
    ['Assassin\'s Garments']       = { Vector3.new(-691.0, -189.0, -422.0) },
    ['Assassin\'s Kimono']         = { Vector3.new(-697.0, -189.0, -422.0), Vector3.new(68.0, -42.0, -246.0) },
    ['Biyo Armor']                 = { Vector3.new(-722.0, -174.0, -435.0) },
    ['Bloody Executioner\'s Blade'] = { Vector3.new(1552.0, -515.0, 1173.0) },
    ['Bloody Raijin Kunai']        = { Vector3.new(121.0, -30.0, -1317.0) },
    ['Bowl']                       = { Vector3.new(-73.0, -37.0, -253.0), Vector3.new(-63.0, -37.0, -271.0), Vector3.new(-2247.0, -172.0, 114.0), Vector3.new(2087.0, -108.0, 1023.0), Vector3.new(-2528.0, -92.0, -2312.0), Vector3.new(-648.0, -188.0, -544.0), Vector3.new(3551.0, 141.0, -11330.0) },
    ['Brawler\'s Outfit']          = { Vector3.new(73.0, -42.0, -246.0) },
    ['Candy Cane Kusanagi']        = { Vector3.new(-2800.0, -198.0, -3908.0) },
    ['Chakra Bow']                 = { Vector3.new(3780.0, 141.0, -11310.0) },
    ['Desert Apprentice']          = { Vector3.new(438.0, 27.0, -336.0) },
    ['Durana Kage']                = { Vector3.new(2074.0, -12.0, 1208.0) },
    ['Durana Kage Hat']            = { Vector3.new(2081.0, -11.0, 1222.0) },
    ['Durana Outfit']              = { Vector3.new(2111.0, -12.0, 1167.0) },
    ['Executioner\'s Blade']       = { Vector3.new(1188.0, -395.0, 1149.0) },
    ['Fighter\'s Outfit']          = { Vector3.new(2171.0, 5.0, 1061.0) },
    ['Frozen Executioner\'s Blade'] = { Vector3.new(-3607.0, -35.0, -3064.0) },
    ['Ghostly Gunbai']             = { Vector3.new(6271.0, -229.0, -15.0) },
    ['Gingerbread Gunbai']         = { Vector3.new(-3393.0, 252.0, -2805.0) },
    ['Golden Asumai']              = { Vector3.new(-2228.0, -170.0, 581.0), Vector3.new(-289.0, -219.0, 859.0), Vector3.new(3680.0, 170.0, -11264.0) },
    ['Golden Halberd']             = { Vector3.new(-225.0, -217.0, 860.0), Vector3.new(3686.0, 171.0, -11273.0), Vector3.new(-3201.0, -99.0, -4999.0) },
    ['Golden Kunai']               = { Vector3.new(64.0, -42.0, -207.0), Vector3.new(-713.0, -174.0, -419.0), Vector3.new(3681.0, 141.0, -11301.0), Vector3.new(-3229.0, -100.0, -5002.0) },
    ['Golden Resanagi']            = { Vector3.new(95.0, -38.0, -218.0), Vector3.new(-733.0, -187.0, -430.0), Vector3.new(3660.0, 144.0, -11314.0), Vector3.new(-3220.0, -95.0, -4999.0) },
    ['Golden Zabunagi']            = { Vector3.new(-715.0, -210.0, -554.0) },
    ['Gunbai']                     = { Vector3.new(-2614.0, -188.0, -1427.0) },
    ['Hallowed Kusanagi']          = { Vector3.new(101.0, -247.0, 316.0) },
    ['Jingle Bell Staff']          = { Vector3.new(-3835.0, 76.0, -2714.0) },
    ['Jolly Gunbai']               = { Vector3.new(-4103.0, 317.0, -2921.0) },
    ['Kimimaro Outfit']            = { Vector3.new(-689.0, -243.0, -200.0) },
    ['Kusanagi']                   = { Vector3.new(232.0, -248.0, 212.0) },
    ['Martial Artist']             = { Vector3.new(-683.0, -106.0, -626.0) },
    ['Metallic Bow']               = { Vector3.new(3795.0, 141.0, -11310.0) },
    ['Molten Executioner\'s Blade'] = { Vector3.new(3871.0, 177.0, -11180.0) },
    ['Moon Rags']                  = { Vector3.new(-870.0, -41.0, 390.0) },
    ['Nutcracker Raijin']          = { Vector3.new(-2641.0, 4.0, -2594.0) },
    ['Onyx Asumai']                = { Vector3.new(-328.0, -222.0, 854.0), Vector3.new(-2249.0, -170.0, 581.0), Vector3.new(3665.0, 170.0, -11264.0) },
    ['Onyx Halberd']               = { Vector3.new(-239.0, -217.0, 860.0), Vector3.new(3659.0, 171.0, -11273.0) },
    ['Onyx Kunai']                 = { Vector3.new(-689.0, -174.0, -425.0), Vector3.new(3681.0, 141.0, -11301.0) },
    ['Onyx Resanagi']              = { Vector3.new(-704.0, -189.0, -420.0), Vector3.new(-714.0, -189.0, -421.0), Vector3.new(3665.0, 144.0, -11314.0) },
    ['Onyx Zabunagi']              = { Vector3.new(-98.0, -181.0, -700.0) },
    ['Peacemaker']                 = { Vector3.new(2164.0, 4.0, 1061.0) },
    ['Pumpkin Samehada']           = { Vector3.new(-1195.0, -298.0, 641.0) },
    ['Raijin Kunai']               = { Vector3.new(63.0, -83.0, -482.0) },
    ['Rain Kage']                  = { Vector3.new(-2535.0, -88.0, 369.0) },
    ['Rain Kage Hat']              = { Vector3.new(-2527.0, -87.0, 354.0) },
    ['Rain Outfit']                = { Vector3.new(-2535.0, -88.0, 340.0) },
    ['Reanimated Cloak']           = { Vector3.new(200.0, -278.0, 263.0) },
    ['Red Anbu Mask']              = { Vector3.new(-2499.0, -39.0, 356.0), Vector3.new(43.0, 1.0, -461.0), Vector3.new(-2957.0, 42.0, -5066.0), Vector3.new(2101.0, -53.0, 1197.0) },
    ['Samehada']                   = { Vector3.new(-1180.0, -304.0, 703.0) },
    ['Senju Armor']                = { Vector3.new(39.0, 102.0, -2407.0) },
    ['Shisui Outfit']              = { Vector3.new(-399.0, 16.0, -919.0) },
    ['Silver Asumai']              = { Vector3.new(-2240.0, -170.0, 581.0), Vector3.new(-296.0, -219.0, 859.0) },
    ['Silver Halberd']             = { Vector3.new(1978.0, -121.0, 1008.0), Vector3.new(-219.0, -217.0, 860.0), Vector3.new(-3191.0, -99.0, -4999.0) },
    ['Silver Kunai']               = { Vector3.new(72.0, -42.0, -207.0), Vector3.new(-699.0, -174.0, -419.0), Vector3.new(-3187.0, -100.0, -5002.0) },
    ['Silver Resanagi']            = { Vector3.new(95.0, -41.0, -230.0), Vector3.new(-745.0, -187.0, -430.0), Vector3.new(1992.0, -117.0, 1008.0), Vector3.new(-3214.0, -96.0, -4999.0) },
    ['Silver Zabunagi']            = { Vector3.new(-712.0, -210.0, -572.0) },
    ['Skeletal Adamantine Staff']  = { Vector3.new(-265.0, -134.0, 965.0) },
    ['Slithering Outfit']          = { Vector3.new(71.0, -249.0, 321.0) },
    ['Snow Kage']                  = { Vector3.new(-3228.0, -42.0, -5008.0) },
    ['Snow Kage Hat']              = { Vector3.new(-3225.0, -41.0, -5029.0) },
    ['Snow Outfit']                = { Vector3.new(-3207.0, -100.0, -5058.0) },
    ['Sorythia Kage']              = { Vector3.new(18.0, 2.0, -392.0) },
    ['Sorythia Kage Hat']          = { Vector3.new(8.0, 3.0, -400.0) },
    ['Sorythia Outfit']            = { Vector3.new(-36.0, 2.0, -422.0) },
    ['Spider Gunbai']              = { Vector3.new(-2437.0, -112.0, -1568.0) },
    ['Spiky Adamantine Staff']     = { Vector3.new(-2202.0, -43.0, 743.0) },
    ['Spooky Kusanagi']            = { Vector3.new(3089.0, 224.0, -908.0) },
    ['Spooky Raijin Kunai']        = { Vector3.new(108.0, -85.0, -519.0) },
    ['Thunder Cloak']              = { Vector3.new(39.0, 102.0, -2382.0) },
    ['Torch']                      = { Vector3.new(-2570.0, -92.0, -2530.0), Vector3.new(-709.0, -173.0, -440.0), Vector3.new(-3519.0, -13.0, -3628.0), Vector3.new(-3207.0, -99.0, -4999.0) },
    ['Tree Samehada']              = { Vector3.new(-4227.0, 340.0, -2932.0) },
    ['Wanderer\'s Outfit']         = { Vector3.new(1479.0, -126.0, 89.0) },
}

D.Merchants = {
    ['Food Merchant']      = { Vector3.new(-2862.0, -134.0, -4761.0), Vector3.new(-2398.0, -173.0, 371.0), Vector3.new(76.0, 211.0, -2341.0), Vector3.new(181.0, -30.0, -424.0) },
    ['Merchant']           = { Vector3.new(3702.0, 144.0, -11044.0), Vector3.new(78.0, 102.0, -2350.0), Vector3.new(1957.0, -35.0, 1290.0), Vector3.new(-2407.0, -173.0, 355.0), Vector3.new(-2876.0, -134.0, -4766.0), Vector3.new(93.0, -42.0, -322.0), Vector3.new(-658.0, -188.0, -423.0) },
    ['Rogue Food Merchant'] = { Vector3.new(-2468.0, -189.0, -1436.0) },
    ['Rogue Merchant']     = { Vector3.new(-2443.0, -189.0, -1437.0) },
}

D.MissionBoards = {
    ['Durana']   = Vector3.new(1806.0, -119.0, 1010.0),
    ['Rain']     = Vector3.new(-2073.0, -20.0, 373.0),
    ['Rogue']    = Vector3.new(-2456.0, -136.0, -1655.0),
    ['Snow']     = Vector3.new(-2909.0, -51.0, -4912.0),
    ['Sorythia'] = Vector3.new(63.0, -36.0, -150.0),
}

D.HostageSpots = {
    ['Hostage']  = Vector3.new(2225.0, -237.0, -832.0),
}

-- Whether hovering above a boss with a given weapon still landed hits when
-- Zero Hub last tried it. drop counts the times it stopped working.
D.ReachHeights = {
    ['Frostarossa|Fist']               = { good = true, drops = 0 },
    ['Frostarossa|Greatsword']         = { good = true, drops = 0 },
    ['Haku Boss|Greatsword']           = { good = true, drops = 0 },
    ['Lava Snake|Fist']                = { good = true, drops = 0 },
    ['Lava Snake|Greatsword']          = { good = true, drops = 0 },
    ['Manda|Fist']                     = { good = true, drops = 0 },
    ['Manda|Greatsword']               = { good = true, drops = 0 },
    ['OldLava Snake|Greatsword']       = { good = false, drops = 2 },
    ['OldManda|Greatsword']            = { good = false, drops = 1 },
    ['The Ringed Samurai|Fist']        = { good = true, drops = 0 },
    ['The Ringed Samurai|Greatsword']  = { good = true, drops = 0 },
}

-- Staff and tester user ids. A flat list goes stale, so the runtime also
-- checks group rank; this is the head start.
D.StaffIds = {
    [11345793] = '65835a2220',
    [17217582] = 'SheMetBlade',
    [31011736] = 'bigboyyolo3456',
    [31629888] = 'LTYLumus',
    [37342066] = 'Silverkyrem',
    [49459780] = 'DaveThepro',
    [52953916] = 'Etheriox',
    [53780332] = 'koginderzas',
    [57103020] = 'Spearess',
    [60775692] = 'Naricorn',
    [74386162] = 'GodVexus',
    [86764079] = 'Yokan_Yum',
    [87747478] = 'moronaidan',
    [107901778] = 'Reesui',
    [119312586] = 'KamXSenju',
    [128315300] = 'ArkhamDeluxe',
    [139781818] = 'bobisonic',
    [150892815] = 'Voxredon',
    [157111034] = 'MehuIsMe',
    [161042395] = 'Bright_Dev',
    [172702694] = 'fiveflowe',
    [231759738] = 'maxy1221648',
    [241388843] = 'MysticProphecy',
    [282014468] = 'ZarosV1',
    [288058021] = 'Re_wave',
    [304065630] = '01ShadowPhantom',
    [354683713] = 'JINX_O',
    [387353353] = 'BIack_Samurai',
    [466789345] = '0js_0',
    [473606392] = 'Xepoza',
    [474865453] = 'LazyAIex',
    [508085084] = 'Ako_Shiba',
    [511743391] = 'dezsr3',
    [520978981] = 'Neopryce122',
    [538971388] = 'zDissy',
    [582368205] = 'Pr1maryPath',
    [673654741] = '6xkopstoot',
    [710298213] = 'Rank020',
    [1137292572] = 'iXaruu',
    [1149146001] = '12xkopstoot',
    [1156499953] = '24xkopstoot',
    [1160684696] = 'archwias',
    [1164534084] = 'lllHope',
    [1204792364] = '6xKarma',
    [1243956735] = 'LineageShu',
    [1247894854] = 'Dungincwestn00by',
    [1250557708] = 'Wearenoobyshahaha',
    [1270201958] = 'lllBlade',
    [1377113297] = 'iigokugamer31',
    [1491875258] = 'Blahiren',
    [1519697468] = 'KarmaWinning',
    [1528783937] = 'Automailer',
    [1529951672] = 'Pr1maryPath1',
    [1711530085] = 'mjselites',
    [1716976846] = 'YubariKam',
    [1720951317] = 'Pr1maryChocolate',
    [1793269248] = 'Kudarila',
    [1799307434] = 'SheMetBIade',
    [1960304043] = 'LX3XF',
    [2243013122] = 'Badtime879',
    [2428461419] = 'YOUteebest',
    [2596982215] = 'Olvaar',
    [2607663329] = 'Korzaak',
    [2618049362] = 'lllFallen',
    [2710379016] = 'Zorlaak',
    [2717696242] = 'Zorzaak',
    [2719338717] = 'KosmicXKA',
    [2736833871] = 'Rorlaak',
    [2758359180] = 'Corlaak',
    [2758439187] = 'Corzaak',
    [2774655371] = 'Dorzaak',
    [2831451017] = 'vKirraa',
    [3017612204] = 'Jorlaak',
    [3017654117] = 'Jorzaak',
    [3017705081] = 'Morzaak',
    [3343130479] = 'Optional_skill',
    [3453187229] = 'LegendaryTimeMachine',
    [3684263155] = 'Yorlaak',
    [3714958361] = 'OrangeCat_4',
    [3715025572] = 'OrangeCat_14',
    [3718843861] = 'SaturdayLateNight',
    [3736319778] = 'Pr1maryBlade',
    [3742354586] = 'Pr1maryKarma',
    [3956414276] = 'xao932',
    [3979760296] = 'Escentrc',
    [3996205226] = 'miimlkyu',
    [4004161457] = 'fiveflowe_1',
    [4246655296] = 'Softough',
    [4292236871] = 'fiveflower3',
    [4416620249] = 'fiveflower4',
    [4611026459] = 'FlawIessXV',
    [4640577493] = 'Aorzaak',
    [4642530236] = 'Vorzaak',
    [4642628874] = 'Worlaak',
    [4642715532] = 'Oorlaak',
    [4866996928] = 'ShibaBalloons',
    [5079866430] = 'fiveflowe_3',
    [5195094765] = 'rexiduping',
    [5197877468] = 'flowers_9992',
    [6080055412] = 'GatesLover74',
    [7005691079] = 'eenee232',
    [7930023797] = 'devmichael7',
    [7951342136] = 'durrageduchiha',
    [8181397058] = 'Bonkierr',
    [8399493581] = 'MyDreamLiesThere',
    [8687736640] = 'justdontworrywho',
    [9569182475] = '6ci6s',
    [9574509752] = '5ci6s',
    [9765879493] = 'Pr1maryJINX',
    [9767396672] = 'Pr1maryVexus',
    [9843914928] = 'xaolegoat',
    [9861780702] = 'howisoloprog',
    [9945560923] = 'Jinxanitor',
    [10145574651] = '6xMosui',
    [10165075586] = 'LineageJINX',
    [10620622946] = 'ZaerysV1',
    [10660488158] = 'Jinxination',
    [11181626207] = 'Gebakken_Pluis',
    [11660813191] = 'pushxao',
}

-- ================================================================
--  LOOKUPS
--  Zero Hub's own files disagree with themselves on spacing:
--  "Lava Snake" in the loot table is "LavaSnake" in the reward
--  rooms, "The Ringed Samurai" is "Samurai", "Barbarit The Rose" is
--  "Barbarit". Everything is matched on a normalised key instead.
-- ================================================================

function D.norm(name)
    if type(name) ~= 'string' then return '' end
    return (name:lower():gsub('[^%a%d]', ''))
end

local function buildIndex(source)
    local index = {}
    for key, value in pairs(source) do
        index[D.norm(key)] = { key = key, value = value }
    end
    return index
end

local roomIndex = buildIndex(D.RewardRooms)
local lootIndex = buildIndex(D.BossLoot)
local npcIndex  = buildIndex(D.NpcSpots)

-- A name is matched exactly first, then by containment either way: the game
-- calls the boss "Barbarit The Rose" and the room is filed under "Barbarit",
-- and "The Ringed Samurai" is filed under "Samurai", which is neither a prefix
-- nor a suffix. Five characters is the floor, so a short key cannot swallow an
-- unrelated name, and the longest match wins.
local MATCH_FLOOR = 5

local function lookup(index, name)
    local wanted = D.norm(name)
    if wanted == '' then return nil end
    local hit = index[wanted]
    if hit then return hit.value, hit.key end
    if #wanted < MATCH_FLOOR then return nil end
    local bestKey, bestValue, bestLen
    for key, entry in pairs(index) do
        if #key >= MATCH_FLOOR
            and (key:find(wanted, 1, true) ~= nil or wanted:find(key, 1, true) ~= nil) then
            if not bestLen or #key > bestLen then
                bestLen, bestKey, bestValue = #key, entry.key, entry.value
            end
        end
    end
    return bestValue, bestKey
end

function D.rewardRoomFor(bossName) return lookup(roomIndex, bossName) end
function D.lootFor(bossName)       return lookup(lootIndex, bossName) end
function D.npcSpotFor(npcName)     return lookup(npcIndex, npcName) end

function D.bossNames()
    local names = {}
    for name in pairs(D.BossLoot) do names[#names + 1] = name end
    table.sort(names)
    return names
end

function D.rewardRoomNames()
    local names = {}
    for name in pairs(D.RewardRooms) do names[#names + 1] = name end
    table.sort(names)
    return names
end

-- item name -> every boss that dropped it, best rate first
local itemIndex
function D.itemIndex()
    if itemIndex then return itemIndex end
    itemIndex = {}
    for boss, entry in pairs(D.BossLoot) do
        for item, count in pairs(entry.drops) do
            local rows = itemIndex[item]
            if not rows then rows = {}; itemIndex[item] = rows end
            rows[#rows + 1] = {
                boss  = boss,
                count = count,
                kills = entry.kills,
                rate  = count / entry.kills,
                thin  = entry.kills < D.THIN_KILLS,
            }
        end
    end
    for _, rows in pairs(itemIndex) do
        table.sort(rows, function(a, b) return a.rate > b.rate end)
    end
    return itemIndex
end

function D.itemNames()
    local names = {}
    for item in pairs(D.itemIndex()) do names[#names + 1] = item end
    table.sort(names)
    return names
end

-- Which boss to kill for an item. Needle is matched case-insensitively
-- anywhere in the item name, so "sharingan" finds "Sharingan Eyes".
function D.bestBossFor(needle)
    if type(needle) ~= 'string' or needle == '' then return nil end
    local wanted = needle:lower()
    local best
    for item, rows in pairs(D.itemIndex()) do
        if item:lower():find(wanted, 1, true) then
            for _, row in ipairs(rows) do
                if not best or row.rate > best.rate then
                    best = { boss = row.boss, item = item, rate = row.rate,
                             count = row.count, kills = row.kills, thin = row.thin }
                end
            end
        end
    end
    return best
end

-- Bosses ordered by items per kill, thin samples last whatever their rate.
function D.bossesByYield()
    local rows = {}
    for boss, entry in pairs(D.BossLoot) do
        rows[#rows + 1] = { boss = boss, perKill = entry.perKill, kills = entry.kills,
                            thin = entry.kills < D.THIN_KILLS }
    end
    table.sort(rows, function(a, b)
        if a.thin ~= b.thin then return b.thin end
        return a.perKill > b.perKill
    end)
    return rows
end

function D.reachOk(bossName, weapon)
    local entry = D.ReachHeights[tostring(bossName) .. '|' .. tostring(weapon)]
    if not entry then return nil end
    return entry.good, entry.drops
end

function D.isStaff(userId)
    local name = D.StaffIds[tonumber(userId) or -1]
    if name == nil then return false end
    return true, (type(name) == 'string' and name or nil)
end

-- ================================================================
--  GEOMETRY
--  Pure: these take and return Vector3 and never read the world.
-- ================================================================

-- The n closest entries of a flat Vector3 list, nearest first.
function D.nearest(list, from, count)
    if typeof(from) ~= 'Vector3' then return {} end
    local rows = {}
    for _, point in ipairs(list) do
        rows[#rows + 1] = { point = point, dist = (point - from).Magnitude }
    end
    table.sort(rows, function(a, b) return a.dist < b.dist end)
    if count and count > 0 then
        while #rows > count do table.remove(rows) end
    end
    return rows
end

-- Same, for a name -> Vector3 map. Returns { name, point, dist }.
function D.nearestNamed(map, from, count)
    if typeof(from) ~= 'Vector3' then return {} end
    local rows = {}
    for name, point in pairs(map) do
        if typeof(point) == 'Vector3' then
            rows[#rows + 1] = { name = name, point = point, dist = (point - from).Magnitude }
        elseif type(point) == 'table' then
            for _, one in ipairs(point) do
                rows[#rows + 1] = { name = name, point = one, dist = (one - from).Magnitude }
            end
        end
    end
    table.sort(rows, function(a, b) return a.dist < b.dist end)
    if count and count > 0 then
        while #rows > count do table.remove(rows) end
    end
    return rows
end

function D.within(point, from, radius)
    if typeof(point) ~= 'Vector3' or typeof(from) ~= 'Vector3' then return false end
    return (point - from).Magnitude <= (radius or 50)
end

-- ================================================================
--  REPORT
-- ================================================================

function D.counts()
    local function size(t)
        local n = 0
        for _ in pairs(t) do n = n + 1 end
        return n
    end
    return {
        rooms    = size(D.RewardRooms),
        bosses   = size(D.BossLoot),
        npcs     = size(D.NpcSpots),
        fruit    = #D.FruitTrees,
        shops    = size(D.ShopSpots),
        merchant = size(D.Merchants),
        boards   = size(D.MissionBoards),
        reach    = size(D.ReachHeights),
        staff    = size(D.StaffIds),
        items    = size(D.itemIndex()),
    }
end

function D.summary()
    local c = D.counts()
    return string.format(
        '%d reward rooms, %d bosses, %d item kinds over %d kills, %d NPC spots, %d fruit trees, %d shops, %d staff ids. Source: %s, not verified against this build.',
        c.rooms, c.bosses, c.items, D.KILLS, c.npcs, c.fruit, c.shops, c.staff, D.SOURCE)
end


-- ================================================================
--  ITEM ICONS
--
--  rin asked for the game's own pictures. They were never in a
--  name-to-icon table: every item in GameManager.Items carries an `ID`
--  field, and the game's own skill UI builds its image with
--
--      "rbxassetid://" .. GameManager.Items[Key].ID
--
--  so the ID is the asset. CONFIRMED from that line in the decompiled
--  ClientGui in rin's own client.
--
--  The table below is baked from the same source as a fallback. Read the
--  live value first with D.itemIcon, because a game update changes an ID
--  and does not tell us.
--  [world_1798534348.rbxlx | place 10266164381 | 2026-12-29 | 385 items]
-- ================================================================
D.ItemIcons = {
    ['Acumen Stone']                           = '91012915272448',
    ['Adamantine Staff']                       = '122229616668974',
    ['Aerial Heavy Attack']                    = '6893281680',
    ['Aging Serum']                            = '113480744516606',
    ['Akimichi Affinity']                      = '83991446229526',
    ['All Star Fruit Bowl']                    = '6874976278',
    ['Alluring Apple']                         = '17684711150',
    ['Alluring Fruit Bowl']                    = '17684725643',
    ['Apparange Fruit Bowl']                   = '6656247255',
    ['Apple']                                  = '5526821264',
    ['Aqua Gem']                               = '6887459990',
    ['Arkoromo\'s Blessing']                   = '8528044293',
    ['Ascended Assassin\'s Garments']          = '81560450487145',
    ['Ascended Orange Jumpsuit']               = '81560450487145',
    ['Assassin\'s Garments']                   = '81560450487145',
    ['Attractive Pain\'s Rinnegan']            = '116919947179443',
    ['Avenger\'s Outfit']                      = '70418310568668',
    ['Ayrui Affinity']                         = '11163520468',
    ['Azure Firework']                         = '86190376438259',
    ['Bag of Ryo']                             = '95859803338262',
    ['Banana']                                 = '5947190031',
    ['Bank Slot']                              = '74060568797158',
    ['Barbarit Wraps']                         = '11156020512',
    ['Basalt Stone']                           = '8528044293',
    ['Beast Key']                              = '10361152941',
    ['Beauty and the Bugs']                    = '106389576911584',
    ['Binding Seal']                           = '8528043336',
    ['Biyo Relic']                             = '10924807159',
    ['Black Flame Gem']                        = '10529181353',
    ['Blazing Madara']                         = '135961632572215',
    ['Blood Transfusion']                      = '8789089933',
    ['Bloodfrost Weapons']                     = '134720522484856',
    ['Bloodline Token']                        = '74060568797158',
    ['Bloodred Wings']                         = '106389576911584',
    ['Bloody Executioner Schematics']          = '132148169347325',
    ['Bloody Raijin Kunai']                    = '98023320145493',
    ['Bloody Raijin Schematics']               = '83218771197999',
    ['Blossom Touch']                          = '126167448442913',
    ['Blue Gates']                             = '105236325166663',
    ['BodyWeld']                               = '78674454561641',
    ['Bolive Crops']                           = '10924811904',
    ['Bolive Soup']                            = '9247129810',
    ['Bowl']                                   = '6104255182',
    ['Broken Biyo Armor']                      = '10048709777',
    ['Broken Leaf Armor']                      = '8722712597',
    ['Broken Mello Armor']                     = '10458592268',
    ['Byakugan Eyes']                          = '10924830958',
    ['Byakugan [Stage 1]']                     = '7246195779',
    ['Byakugan [Stage 2]']                     = '7246195779',
    ['Byakugan [Stage 3]']                     = '7246195779',
    ['Byakugan [Stage 4]']                     = '7246195779',
    ['Candy']                                  = '96816874499079',
    ['Candy Cane']                             = '89991732037434',
    ['Candy Cane Kusanagi Schematics']         = '100163994513300',
    ['Chain Pull']                             = '11639183423',
    ['Chakra Bow']                             = '139610963880030',
    ['Chakra Crops']                           = '10924817115',
    ['Chakra Exchange']                        = '8204672598',
    ['Chakra Fragments']                       = '6635420276',
    ['Chakra Fruit']                           = '8144391738',
    ['Chakra Heart']                           = '10924820422',
    ['Chakra Infused Slam']                    = '11639186582',
    ['Chakra Scroll']                          = '8582006277',
    ['Chakra Shaaard']                         = '6634507203',
    ['Chakra Shard']                           = '6634507203',
    ['Chakra Soup']                            = '9247128957',
    ['Chakrabone']                             = '6509579101',
    ['Charged Ram']                            = '11639188976',
    ['Charming Shisui']                        = '92062228885588',
    ['Chef\'s Kiss']                           = '10925183680',
    ['Chickenanga Meat Bowl']                  = '6886885033',
    ['Chidori']                                = '7182549279',
    ['Chip Damage']                            = '7177951631',
    ['Cloak Of Lightning']                     = '8789089933',
    ['Cloak Of Lightning [Stage 2]']           = '133990498740221',
    ['Cloning Scroll']                         = '8789136282',
    ['Coalescence']                            = '10361132081',
    ['Combat Scroll']                          = '8582006277',
    ['Cookbook']                               = '10361152941',
    ['Coral Emerge']                           = '79687367076244',
    ['Crimson Ring']                           = '78674454561641',
    ['Crimson Shark']                          = '76363679007243',
    ['Critical Damage']                        = '10924848166',
    ['Curious Bone']                           = '133784908219880',
    ['Cursed Fragments']                       = '11911532919',
    ['Cursed Gates']                           = '96848559648038',
    ['Cursed Schematics']                      = '140018600067248',
    ['Customization Token']                    = '74060568797158',
    ['Deathly Chains']                         = '132212335118055',
    ['Desolated Key']                          = '8722770053',
    ['Doom Cloak']                             = '128200721410073',
    ['Doom Mask']                              = '128200721410073',
    ['Doomed Haku\'s Outfit']                  = '88917540541163',
    ['Doomed Pain\'s Rinnegan']                = '137428407116668',
    ['Dragonic Flames']                        = '7174294477',
    ['Dynamic Entry']                          = '9467828290',
    ['Earth Golem']                            = '10524446216',
    ['Earth Wall']                             = '7174334386',
    ['Enchanted Banana']                       = '85958281768667',
    ['Enchanted Ketsuryugan']                  = '124088995375192',
    ['Enchanted Wings']                        = '124625368373864',
    ['Evergreen Heart']                        = '10924852383',
    ['Evil Blood']                             = '113177998590370',
    ['Executioner Schematics']                 = '140018600067248',
    ['Extraction Spoon']                       = '11242652553',
    ['Festive Bugs']                           = '131543971123653',
    ['Festive Cracker']                        = '102700093995041',
    ['Festive Wings']                          = '116575857506721',
    ['Fighter\'s Wraps']                       = '11272168715',
    ['Fireball']                               = '6970371932',
    ['Flame Company']                          = '8204563340',
    ['Flame Gem']                              = '6887459132',
    ['Flame Scroll']                           = '11272168715',
    ['Flaming Heart']                          = '10924820422',
    ['Flower Bouquet']                         = '8582006277',
    ['Freshwater Bowl']                        = '6656246414',
    ['Frigid Summoning']                       = '120560670052440',
    ['Frosted Fruit Bowl']                     = '105758316795124',
    ['Frosty Itachi']                          = '92174749625652',
    ['Frosty Madara']                          = '102148910269925',
    ['Frosty Obito']                           = '94708734692300',
    ['Frosty Pear']                            = '79779651415475',
    ['Frosty Sasuke']                          = '124216436114827',
    ['Frosty Shisui']                          = '129720800734086',
    ['Frozen Chains']                          = '75124446020465',
    ['Frozen Executioner Schematics']          = '76223104093725',
    ['Frozen Relic']                           = '6874854383',
    ['Fruit Of Forgetfulness']                 = '11239212617',
    ['Gaara Affinity']                         = '118197897617001',
    ['Gale Palm']                              = '8204674389',
    ['Ghostly Bracelet']                       = '8011520572',
    ['Ghostly Gunbai']                         = '122229616668974',
    ['Ghostly Gunbai Schematics']              = '94167151531609',
    ['Ghostly Itachi']                         = '132578563096908',
    ['Ghostly Pumpkin Head']                   = '116175810000323',
    ['Gingerbread Gunbai']                     = '122229616668974',
    ['Gingerbread Gunbai Schematics']          = '85736526281548',
    ['Gloweed']                                = '11760742618',
    ['Glowing Bones']                          = '101202586977638',
    ['Glowing Trait Scroll']                   = '86754771661288',
    ['Gold Bracelet']                          = '5949023095',
    ['Gold Dust Scroll']                       = '8582006277',
    ['Gold Enclosed Ring']                     = '5965582961',
    ['Gold Infusions']                         = '7177951631',
    ['Gold Necklace']                          = '5949023217',
    ['Gold Ring']                              = '5949023388',
    ['Golden Asumai']                          = '8144478245',
    ['Golden Halberd']                         = '7277783673',
    ['Golden Kunai']                           = '6363072181',
    ['Golden Resanagi']                        = '6358323894',
    ['Golden Switchpowder']                    = '8722715060',
    ['Golden Zabunagi']                        = '6992486595',
    ['Gourd']                                  = '121786409776019',
    ['Green Firework']                         = '75863897670260',
    ['Green Gates']                            = '11269350690',
    ['Ground Gem']                             = '6887462240',
    ['Grounds Key']                            = '8722769066',
    ['Gunbai']                                 = '122229616668974',
    ['Gunbai Schematics']                      = '86786108684711',
    ['Gunbai Twister']                         = '7174326332',
    ['Hallowed Blood Weapons']                 = '130302498939530',
    ['Hallowed Byakugan']                      = '113943536062701',
    ['Hallowed Kusanagi']                      = '138534012942474',
    ['Hallowed Kusanagi Schematics']           = '136185921257587',
    ['Hallowed Neji']                          = '119411308219028',
    ['Hallowed Summoning']                     = '139318861286214',
    ['Hallowed Wings']                         = '116175810000323',
    ['Halo']                                   = '106389576911584',
    ['Haruno Affinity']                        = '120274348230537',
    ['Harvest Wings']                          = '90764876654911',
    ['Hashirama Cells']                        = '11639243346',
    ['Healing Assist']                         = '126167448442913',
    ['Healing Scroll']                         = '9480423710',
    ['Healing Zone']                           = '8144467219',
    ['Heartbreaker Glasses']                   = '106389576911584',
    ['Hellbound Obito']                        = '89249904484531',
    ['Hinata\'s Byakugan']                     = '7246195779',
    ['Hoshigaki Affinity']                     = '11163518681',
    ['Hundred Healings']                       = '9480271723',
    ['Ice Gem']                                = '131324952306268',
    ['Ice Heart']                              = '10924852383',
    ['Ice Scroll']                             = '10361137546',
    ['Icy Pumpkin Head']                       = '116175810000323',
    ['Icy Sasuke\'s Rinnegan']                 = '98439109195109',
    ['Icy Zetsu']                              = '99116584133655',
    ['Increased Infusion Time']                = '7177951631',
    ['Infernal Fragments']                     = '15187922212',
    ['Infernal Sasuke']                        = '87233369912627',
    ['Infernal Schematics']                    = '140018600067248',
    ['Infernal Wood']                          = '72458979359602',
    ['Injury Heal']                            = '11639160808',
    ['InnKeeper\'s Letter']                    = '6843082302',
    ['Iron Sand Scroll']                       = '8582006277',
    ['Isobu Cloak']                            = '11269350690',
    ['Isobu Soul']                             = '134388170034788',
    ['Isobu Tail']                             = '95859803338262',
    ['Itachi\'s Eternal Mangekyo']             = '11263859792',
    ['Itachi\'s Mangekyo']                     = '9484712296',
    ['Jingle Bell Staff']                      = '97293628329475',
    ['Jingle Bell Staff Schematics']           = '93660059382647',
    ['Jolly Beard']                            = '128200721410073',
    ['Jolly Gunbai']                           = '122229616668974',
    ['Jolly Gunbai Schematics']                = '112593208820256',
    ['Jolly Hat']                              = '128200721410073',
    ['Kamui Essence']                          = '10924852383',
    ['Ketsuryugan Eyes']                       = '88724877064873',
    ['Ketsuryugan [Stage 1]']                  = '127702680893576',
    ['Ketsuryugan [Stage 2]']                  = '137018271214942',
    ['Ketsuryugan [Stage 3]']                  = '74500207900585',
    ['Kunai Throw']                            = '7277782306',
    ['Kurenai\'s Blessing']                    = '10925200820',
    ['Kusanagi']                               = '101511175203645',
    ['Kusanagi Schematics']                    = '90620025231327',
    ['Large Ice Heart']                        = '10924852383',
    ['Lava Horn']                              = '10361137546',
    ['Lava Snakeskin']                         = '75399420230136',
    ['Leaf Whirlwind']                         = '9467861275',
    ['Lee Affinity']                           = '112243005047476',
    ['Life Up Fruit']                          = '6874854383',
    ['Lightning Ripple']                       = '7255566856',
    ['Lightning Scroll']                       = '8789136282',
    ['Lightning Stream']                       = '7193886301',
    ['Limb Blossom']                           = '9480271723',
    ['Love Fragments']                         = '89024392910061',
    ['Madara\'s Eternal Mangekyo']             = '139791763329895',
    ['Madara\'s Mangekyo']                     = '108272000086081',
    ['Manganana Fruit Bowl']                   = '6656247624',
    ['Mangekyo Eyes']                          = '11242510768',
    ['Mango']                                  = '5947190287',
    ['Mashed Up Cells']                        = '11760800933',
    ['Mastery Scroll']                         = '121097120944142',
    ['Matatabi Cloak']                         = '11269350690',
    ['Matatabi Soul']                          = '126211013131318',
    ['Matatabi Tail']                          = '95859803338262',
    ['Mello Relic']                            = '10924837998',
    ['Memory Soul']                            = '17602146417',
    ['Menacing Pain\'s Rinnegan']              = '96466590267364',
    ['Metallic Bow']                           = '92687568928640',
    ['Molten Executioner Schematics']          = '104837333792449',
    ['Multi Kunai Throw']                      = '7282103827',
    ['Neji\'s Byakugan']                       = '7246195779',
    ['Nocturne Wings']                         = '124168774436345',
    ['Nourished']                              = '6915154832',
    ['Nutcracker Raijin']                      = '7277783114',
    ['Nutcracker Raijin Schematics']           = '108734139668149',
    ['Obito\'s Eternal Mangekyo']              = '11266409852',
    ['Obito\'s Mangekyo']                      = '7286096199',
    ['Onyx Asumai']                            = '8144480334',
    ['Onyx Halberd']                           = '7277784313',
    ['Onyx Kunai']                             = '6450255956',
    ['Onyx Resanagi']                          = '6445487927',
    ['Onyx Zabunagi']                          = '6992493481',
    ['Orange']                                 = '5947190615',
    ['Orange Jumpsuit']                        = '81560450487145',
    ['OutKeeper\'s Letter']                    = '6843082302',
    ['Overhead Spin']                          = '11639199021',
    ['Pain\'s Rinnegan']                       = '10809160363',
    ['Parkour Scroll']                         = '8582006277',
    ['Pear']                                   = '5947190893',
    ['Pearapple Fruit Bowl']                   = '6656248048',
    ['Peppermint Bow']                         = '88570828495761',
    ['Phantom Bugs']                           = '102336006202533',
    ['Phantom Shisui']                         = '105691816394563',
    ['Phoenix Flower']                         = '7174298850',
    ['Pink Firework']                          = '85581659357077',
    ['Poison Gem']                             = '10924875330',
    ['Progression Soul']                       = '17602147796',
    ['Pumpkin']                                = '11639149080',
    ['Pumpkin Samehada Schematics']            = '83781986016789',
    ['Pumpkin Zetsu']                          = '132625004373050',
    ['Pumpkinana Fruit Bowl']                  = '11639207784',
    ['Pure Wings']                             = '106389576911584',
    ['Purple Pumpkin Head']                    = '116175810000323',
    ['Quicksand']                              = '107297190933279',
    ['Raijin Kunai']                           = '97293628329475',
    ['Raijin Schematics']                      = '92329431574626',
    ['Ramen']                                  = '6656248718',
    ['Rasenshuriken']                          = '73296706468819',
    ['Reanimated Soul']                        = '10420074818',
    ['Reanimation Token']                      = '74060568797158',
    ['Red Gates']                              = '75671451116742',
    ['Redsmith\'s Mold']                       = '9952353338',
    ['Revival Healing']                        = '7267050653',
    ['Ring Schematics']                        = '11639167608',
    ['Rinnegan Eyes']                          = '11156009893',
    ['Rising Wind']                            = '6915158186',
    ['Rudolph\'s Antlers']                     = '128200721410073',
    ['Rudolph\'s Nose']                        = '88917540541163',
    ['Saltwater Seaweed Bowl']                 = '6887188283',
    ['Samehada Schematics']                    = '134060452334251',
    ['Samurai Soul']                           = '95217265686605',
    ['Sand Cloud']                             = '135856279379052',
    ['Sand Masoleum']                          = '93679273226400',
    ['Sand Scroll']                            = '8582006277',
    ['Sand Suspension']                        = '98494237628015',
    ['Sand Tsunami']                           = '83253058004510',
    ['Sasuke\'s Eternal Mangekyo']             = '15190048032',
    ['Sasuke\'s Mangekyo']                     = '10800228871',
    ['Sasuke\'s Rinnegan']                     = '106514074149219',
    ['Sauna Leaf']                             = '8582006277',
    ['Sealing Banners']                        = '8528043840',
    ['Sealing Barrier Rod']                    = '8722713596',
    ['Sealing Bells']                          = '8722722183',
    ['Sealing Floor']                          = '8528032736',
    ['Sealing Scroll']                         = '8582006277',
    ['Seaweed']                                = '6887297179',
    ['Self Injury Heal']                       = '9480271723',
    ['Self Purification']                      = '8144462458',
    ['Senju Affinity']                         = '90557349010965',
    ['Senju Essence']                          = '11163518681',
    ['Sharingan Eyes']                         = '10924835061',
    ['Sharingan [Stage 1]']                    = '7174326332',
    ['Sharingan [Stage 2]']                    = '7245353709',
    ['Sharingan [Stage 3]']                    = '7245930185',
    ['Shark Transformation']                   = '8528043336',
    ['Shattered Mask']                         = '139318861286214',
    ['Shisui\'s Eternal Mangekyo']             = '120599021548031',
    ['Shisui\'s Mangekyo']                     = '84921057592517',
    ['Shukaku Cloak']                          = '11269350690',
    ['Shukaku Soul']                           = '94186640999329',
    ['Shukaku Tail']                           = '95859803338262',
    ['Silver Asumai']                          = '8144475545',
    ['Silver Bracelet']                        = '5965583425',
    ['Silver Enclosed Ring']                   = '5965583809',
    ['Silver Halberd']                         = '7277783114',
    ['Silver Kunai']                           = '6363071873',
    ['Silver Necklace']                        = '5965583248',
    ['Silver Resanagi']                        = '6358323507',
    ['Silver Ring']                            = '5965583646',
    ['Silver Zabunagi']                        = '6992492755',
    ['Skeletal Adamantine Staff']              = '127383119656728',
    ['Skeletal Staff Schematics']              = '70446772549612',
    ['Skeleton Key']                           = '10361152941',
    ['Small Gourd']                            = '79687367076244',
    ['Smoldering Earth']                       = '6915154832',
    ['Snakeskin']                              = '10925200820',
    ['Snowglobe']                              = '103617141655048',
    ['Snowman Head']                           = '128200721410073',
    ['Soaked InnKeeper\'s Letter']             = '6843082907',
    ['Spark Gem']                              = '8144526742',
    ['Sparked Stamina']                        = '7246195779',
    ['Spider Gunbai']                          = '122229616668974',
    ['Spider Gunbai Schematics']               = '96861971677747',
    ['Spiky Adamantine Staff']                 = '127383119656728',
    ['Spiky Staff Schematics']                 = '76457897771624',
    ['Spooky Gem']                             = '96100751344684',
    ['Spooky Kusanagi']                        = '88510663313749',
    ['Spooky Kusanagi Schematics']             = '111145108401664',
    ['Spooky Raijin Kunai']                    = '120286515187107',
    ['Spooky Raijin Schematics']               = '86048126705998',
    ['Staff Schematics']                       = '106567006313891',
    ['Surgical Kit']                           = '112540498337369',
    ['Switchpowder']                           = '8722715060',
    ['Tangerina Fruit Bowl']                   = '6656248396',
    ['Toothy Mask']                            = '139318861286214',
    ['Torch']                                  = '6501408517',
    ['Toxic Pumpkin Head']                     = '116175810000323',
    ['Training Bells']                         = '8722715060',
    ['Trait Scroll']                           = '78378114625487',
    ['Treat Basket']                           = '117233569289772',
    ['Tree Samehada Schematics']               = '90588159422501',
    ['Triple Jump']                            = '6877023841',
    ['Twin Strike']                            = '11639201780',
    ['Uzumaki Affinity']                       = '11163519726',
    ['Valentine Bow']                          = '82401888387375',
    ['Vampiric Hinata']                        = '95111318037442',
    ['Vampiric Sasuke\'s Rinnegan']            = '134367048839064',
    ['Void Pumpkin Head']                      = '116175810000323',
    ['Water Bowl']                             = '6104255750',
    ['Water Dragon']                           = '7267054991',
    ['Water Fountain']                         = '7277779994',
    ['Water Pool']                             = '7267053588',
    ['Water Wave']                             = '8528045395',
    ['Weld']                                   = '109986783617607',
    ['Wind Discs']                             = '6893281680',
    ['Wind Gem']                               = '6887463895',
    ['Wind Scroll']                            = '8582006277',
    ['Wind Tornado']                           = '8144471829',
    ['Wired Kunai']                            = '10924848166',
    ['Worm Stone']                             = '8528044293',
    ['Wrapped Executioner Schematics']         = '94388553161263',
    ['Yellow Firework']                        = '93209780707328',
    ['Yellow Pumpkin Head']                    = '116175810000323',
    ['Yin Seal']                               = '9480247797',
    ['Yuki Affinity']                          = '122899636836544',
}

--- The asset id for an item's picture, as 'rbxassetid://N'.
--- Live value from GameManager wins; the baked table is the fallback; nil
--- when neither has it, which the caller must handle rather than draw a
--- blank image.
function D.itemIcon(name, gm)
    if type(name) ~= 'string' or name == '' then return nil end
    local id
    if type(gm) == 'table' and type(gm.Items) == 'table' then
        local entry = gm.Items[name]
        if type(entry) == 'table' then
            local raw = rawget(entry, 'ID')
            if type(raw) == 'string' and raw ~= '' and string.match(raw, '^%d+$') then
                id = raw
            end
        end
    end
    id = id or D.ItemIcons[name]
    if not id then return nil end
    return 'rbxassetid://' .. id
end

-- ── ZONE ICONS ──────────────────────────────────────────────────
--  rin asked for the game's icons three times. The world save could not
--  answer it: 494 named images, every one UI furniture, and no table
--  mapping a name to a picture. Dumping the live GUI tree found four
--  village pictures under Mainframe.VillagesWidget.Villages.<name>, and
--  the path to the rest:
--
--      TravelFrame.LocationImage.Image = "rbxassetid://"
--          .. GameManager.TeleportLocations[Data.TextLabel.Text].ID
--
--  CONFIRMED, lifted whole out of GameManager.TeleportLocations in the
--  2026-12-28 client dump: every travel destination's own icon, with the
--  order the game lists them in. Same shape as the item icons, which came
--  off GameManager.Items[Key].ID.
D.ZoneIcons = {
    ['Sorythia Village'] = { order = 1, id = '120245146510972' },
    ['Windy Plains 1'] = { order = 2, id = '100358228611442' },
    ['Windy Plains 2'] = { order = 3, id = '112962419707859' },
    ['Windy Plains 3'] = { order = 4, id = '84306848572861' },
    ['Rosemary Pit'] = { order = 5, id = '102889024477564' },
    ['Biyo Bay'] = { order = 6, id = '120610074012701' },
    ['Passageway'] = { order = 7, id = '74738255831148' },
    ['The Oasis'] = { order = 8, id = '111864290620247' },
    ['Durana Village'] = { order = 9, id = '137985919114403' },
    ['Serpent\'s Cove Entrance'] = { order = 10, id = '83752704924082' },
    ['Foot Of The Serpent\'s Cove'] = { order = 11, id = '132933413624819' },
    ['Training Grounds'] = { order = 12, id = '126580943447476' },
    ['Rain Village'] = { order = 13, id = '129704568751029' },
    ['Fort Mello'] = { order = 14, id = '92052966490139' },
    ['Rose Bay'] = { order = 15, id = '117377012257969' },
    ['The Expanse'] = { order = 16, id = '92311183277030' },
    ['Combat Hall'] = { order = 17, id = '107129252076329' },
    ['Chakra\'s Edge'] = { order = 18, id = '131195564872143' },
    ['Arctic Cove'] = { order = 19, id = '121564356496207' },
    ['Twin Peaks'] = { order = 20, id = '111716183207251' },
    ['The Ascent'] = { order = 21, id = '84825746139376' },
    ['Permafrost Plain'] = { order = 22, id = '116559165131306' },
    ['Snow Village'] = { order = 23, id = '84104697094050' },
    ['Flaming Depths'] = { order = 24, id = '125083928096267' },
}

-- CONFIRMED by dumping the running client's GUI on 2026-12-29: the village
-- crest each one draws in Mainframe.VillagesWidget.Villages.<name>.ImageLabel.
-- These are not in TeleportLocations, which carries the village's travel
-- destination picture instead, so both are kept.
D.VillageCrests = {
    ['Sorythia'] = '94457003614194',
    ['Durana'] = '77422196808719',
    ['Rain'] = '81667940481416',
    ['Snow'] = '76612503113745',
}

--- 'rbxassetid://...' for a travel destination, or nil when the game has no
--- picture for that name. nil, not a placeholder: a missing icon has to be
--- distinguishable from one that failed to load.
function D.zoneIcon(name)
    if type(name) ~= 'string' or name == '' then return nil end
    local row = D.ZoneIcons[name]
    if row then return 'rbxassetid://' .. row.id end
    local crest = D.VillageCrests[name]
    if crest then return 'rbxassetid://' .. crest end
    -- 'Durana' should find 'Durana Village', because the village widget and
    -- the travel list name the same place two ways.
    local lowered = string.lower(name)
    for key, row2 in pairs(D.ZoneIcons) do
        if string.find(string.lower(key), lowered, 1, true) then
            return 'rbxassetid://' .. row2.id
        end
    end
    return nil
end

function D.zoneNames()
    local out = {}
    for key in pairs(D.ZoneIcons) do out[#out + 1] = key end
    table.sort(out, function(a, b) return D.ZoneIcons[a].order < D.ZoneIcons[b].order end)
    return out
end

-- ── BOSS REWARD SPOTS ───────────────────────────────────────────
--  Confirmed as values from the Zero Hub workspace dump rin captured
--  (room_spots.json, 2026-12-28). They are that hub's reward-room spots,
--  one per boss, not positions measured here.
--
--  Derived, and the reason they are useful: against the three boss floor
--  parts this hub has measured on rin's own client, the matching reward spot
--  sits 47.8 studs from MandaFloor, 58.5 from LavarossaFloor and 215.2 from
--  BarbaritFloor, with Y inside three studs each time. So a spot is a place
--  to stand in the boss's own region, well inside Roblox's streaming radius.
--  It is NOT the boss's position and must never be reported as one.
D.BossRewardSpots = {
    ['Barbarit']     = { -1032.608, 259.857, -1413.803 },
    ['ChakraKnight'] = { 2831.306, -126.395, -1153.260 },
    ['Gaara']        = { 5883.000, -173.000, 761.000 },
    ['Haku']         = { -3787.606, -239.513, -9720.798 },
    ['Hyuga']        = { -675.393, -360.765, -728.650 },
    ['Isobu']        = { -3574.024, -389.462, -767.108 },
    ['LavaSnake']    = { 2396.200, -549.900, -13982.200 },
    ['Lavarossa']    = { -500.180, -314.966, -192.990 },
    ['Manda']        = { 1527.234, -536.895, 727.320 },
    ['Matatabi']     = { 302.873, -148.483, -2723.952 },
    ['Samurai']      = { 4609.623, 11.741, -10094.311 },
    ['Shukaku']      = { 1945.698, -126.372, -1212.717 },
    ['Tairock']      = { -121.500, -216.989, -1071.500 },
    ['WoodenGolem']  = { -4704.297, 335.270, -2941.317 },
}

--- The reward spot for a boss, matched by name. Returns x, y, z and the key
--- that matched, or nil.
---
--- The match itself is DERIVED, not confirmed: the dump keys a spot by a
--- short name ("Samurai") and the game names the boss in full ("The Ringed
--- Samurai"), so this compares with spaces and case removed and takes the
--- longest key that fits. The key is returned so the caller can show it and a
--- wrong match is visible rather than silent.
function D.bossRewardSpot(name)
    if type(name) ~= 'string' or name == '' then return nil end
    local flat = string.lower((string.gsub(name, '%s+', '')))
    local bestKey, bestLen = nil, 0
    for key in pairs(D.BossRewardSpots) do
        local keyFlat = string.lower((string.gsub(key, '%s+', '')))
        if string.find(flat, keyFlat, 1, true) and #keyFlat > bestLen then
            bestKey, bestLen = key, #keyFlat
        end
    end
    if bestKey == nil then return nil end
    local spot = D.BossRewardSpots[bestKey]
    return spot[1], spot[2], spot[3], bestKey
end

-- ── ONE ICON RESOLVER ───────────────────────────────────────────
--  Four files had their own copy of this: the drop scanner, the boss census,
--  the shop list and the bank list, each with its own cache and its own
--  GameManager require. Four copies of the same lookup is four places for
--  the next asset change to be half-fixed, and rin asked for the icons to be
--  part of the UI rather than bolted to whichever card needed them.
--
--  This is that lookup, once. It requires GameManager on first use and keeps
--  it, caches each name's answer including the misses, and answers nil for a
--  name the game has no picture for. nil is the right answer: the list
--  widget draws the name's first letter instead, and inventing a picture
--  would be worse than a letter.
local iconCache, gmCache, gmTried = {}, nil, false

local function gameManager()
    if gmTried then return gmCache end
    gmTried = true
    local storage = game:GetService('ReplicatedStorage')
    local holder = storage and storage:FindFirstChild('GameManager')
    local ok, got = pcall(function() return holder and require(holder) or nil end)
    if ok and type(got) == 'table' then gmCache = got end
    return gmCache
end

--- The game's own picture for an item, as an rbxassetid:// string, or nil.
function D.icon(name)
    if type(name) ~= 'string' or name == '' then return nil end
    local held = iconCache[name]
    if held ~= nil then return held ~= false and held or nil end
    local url = nil
    local ok, got = pcall(D.itemIcon, name, gameManager())
    if ok and type(got) == 'string' then url = got end
    iconCache[name] = url or false
    return url
end

--- Forget what has been looked up, so a game update does not need a rejoin.
function D.forgetIcons()
    iconCache, gmCache, gmTried = {}, nil, false
end

State.BloodlinesData = D

return D

end
